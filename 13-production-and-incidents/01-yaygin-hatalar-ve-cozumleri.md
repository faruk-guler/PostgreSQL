# Üretim (Production) Hataları ve Çözüm Senaryoları

Veritabanı sunucularında en sık karşılaşılan başlangıç ve operasyon hatalarının nedenleri ve çözüm yolları aşağıda listelenmiştir.

## 1. Servis Başlatma ve Bağlantı Hataları

### Port Çakışması (Address already in use)
```log
LOG:  could not bind IPv4 socket: Address already in use
HINT:  Is another postmaster already running on port 5432?
FATAL:  could not create TCP/IP listen socket
```
**Neden:** Sunucuda zaten çalışan başka bir PostgreSQL (veya 5432 portunu kullanan başka bir servis) var. 
**Çözüm:** `ss -ltnp | grep 5432` komutu ile portu kimin kullandığına bakın. Eski process asılı kaldıysa `kill` ile sonlandırın veya `postgresql.conf` dosyasından portu `5433` olarak değiştirin.

### Bağlantı Reddedildi (Connection refused)
```log
psql: could not connect to server: Connection refused
        Is the server running on host "server.joe.com" and accepting
        TCP/IP connections on port 5432?
```
**Neden:** PostgreSQL çalışmıyor veya yalnızca `localhost`'u dinliyor.
**Çözüm:** Önce servisin çalıştığını doğrulayın. `postgresql.conf` içinde `listen_addresses` değerine sunucunun iç ağ adresi yazılmalıdır (örn. `'localhost,192.168.1.5'`; restart gerekir). `'*'` tüm ağ kartlarını dinler, internete açık sunucuda kullanmayın. Güvenlik duvarının (Firewall) 5432 portuna izin verip vermediği kontrol edilmelidir.

### Yetki Hatası (Permission denied)
```log
ERROR: could not set permissions on directory "/var/lib/pgsql": Permission denied
```
**Neden:** Genellikle Linux üzerinde SELinux veya AppArmor'un PostgreSQL'in dosyalara erişmesini engellemesinden kaynaklanır. Veya `/var/lib/pgsql` dizininin sahibi `postgres` kullanıcısı değildir.
**Çözüm:** `chown -R postgres:postgres /var/lib/pgsql` komutu ile sahiplik düzeltilir. Sorun SELinux ise onu kapatmayın, dizinin etiketini onarın:

```bash
ausearch -m avc -ts recent | grep postgres      # Engelleyen SELinux mu?
restorecon -Rv /var/lib/pgsql                   # Standart dizin
# Özel dizin kullanıyorsanız önce etiketi tanımlayın:
semanage fcontext -a -t postgresql_db_t "/data/pgsql(/.*)?"
restorecon -Rv /data/pgsql
```

---

## 2. Kaynak Tüketimi Hataları

### Bellek Sınırı (Shared Memory)
```log
FATAL:  could not map anonymous shared memory: Cannot allocate memory
HINT:  This error usually means that PostgreSQL's request for a shared memory segment exceeded available memory, swap space, or huge pages.
```
**Neden:** `shared_buffers` değeri sunucudaki boş RAM'den (veya ayrılmış huge page miktarından) büyük.
**Çözüm:** `shared_buffers` değerini düşürün (başlangıç için RAM'in %25'i) veya `vm.nr_hugepages` değerini artırın. Eski kaynaklarda geçen `kernel.shmmax` ayarı PG 9.3'ten beri bu soruna çözüm değildir.

### Disk Dolması (No space left on device)
```log
PANIC:  could not write to file "pg_wal/xlogtemp.1234": No space left on device
ERROR:  could not extend file "base/16384/24580": No space left on device
```
**Neden:** Veritabanının veya logların yazıldığı disk tamamen dolmuştur. `pg_wal` diski dolduğunda PostgreSQL anında (PANIC) kapanır; veri diski dolduğunda ise yazma sorguları hata verir.
**Çözüm:** Disk temizlenmeli (Eski sunucu logları, gereksiz Temp dosyaları) veya diskin kapasitesi artırılmalıdır. (Ayrıca Tablespace kullanılarak veriler başka bir diske kaydırılabilir). `pg_wal` içindeki dosyalar **asla** elle silinmez.

### Semafor Sınırı (Yanıltıcı "No space left on device")
```log
FATAL:  could not create semaphores: No space left on device
DETAIL:  Failed system call was semget(5440126, 17, 03600).
```
**Neden:** Mesaj aynı olsa da sorun disk **değildir**. İşletim sisteminin semafor sınırı (`SEMMNI` / `SEMMNS`) dolmuştur. Bu hata yalnızca System V semaforu kullanan kurulumlarda görülür; PG 10'dan beri Linux'ta varsayılan POSIX semaforudur ve bu sınıra takılmaz.
**Çözüm:** `sysctl kernel.sem` ile mevcut değeri görüp artırın (örn. `kernel.sem = 250 32000 100 128`) veya `max_connections` değerini düşürün.

---

## 3. Felaket Kurtarma (Failover ve Split-Brain)

Streaming Replication kullanan sistemlerde Master sunucu çökerse ve Standby sunucu (Replica) yeni Master yapılırsa (Failover), eski çöken Master sunucu geri döndüğünde (Network tekrar geldiğinde) ne yapılmalıdır?

### Senaryo 1: Hızlı Geri Dönüş
Eski Master **düzgün kapatılmışsa** ve son WAL'ı Standby'a ulaştıysa: `standby.signal` dosyası oluşturulup `primary_conninfo` yeni Master'a yönlendirilerek Standby olarak bağlanabilir.

Çöktüyse kesintinin kısa olması yeterli değildir: Standby'a ulaşmamış tek bir işlem bile geçmişleri ayırır ve sunucu şu hatayı verir: `new timeline ... forked off current database system timeline ... before current recovery point`. Bu durumda Senaryo 2 uygulanır.

### Senaryo 2: Uzun Kesinti ve Ayrışma (Split-Brain Riski)
Eğer eski Master saatler sonra geri gelirse ve bu süre zarfında yeni Master'a binlerce yeni veri yazıldıysa: İki sunucunun da geçmişi (Timeline) birbirinden tamamen kopmuştur. Eski Master'ı mevcut haliyle sisteme Standby olarak **ekleyemezsiniz.**
*   **Çözüm A (Küçük Veritabanları):** Eski Master'ın veri klasörü tamamen silinir ve yeni Master'dan sıfırdan `pg_basebackup` alınır.
*   **Çözüm B (Devasa Veritabanları):** Sıfırdan kopyalama işlemi Terabaytlarca veri için imkansızdır. Bu durumda `pg_rewind` aracı kullanılır. Bu araç, iki sunucu arasındaki zaman çizgisini karşılaştırır, sadece değişen blokları bulur ve eski Master'ı yeni Master'ın arkasına hizalar (Rewind). Büyük zaman tasarrufu sağlar. Ön koşul: data checksums açık olmalı veya `wal_log_hints = on` ayarı **çökmeden önce** yapılmış olmalıdır.

    ```bash
    # Eski Master'da; PostgreSQL kapalıyken, postgres kullanıcısıyla
    pg_rewind -D /var/lib/pgsql/16/data -R -P \
      --source-server='host=yeni-master user=postgres dbname=postgres'
    ```
