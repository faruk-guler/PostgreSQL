# Yedekleme ve Kurtarma (Backup & Recovery)

> **Bölüm Kapsamı:** Mantıksal ve Fiziksel Yedekleme, PITR (Point-in-Time Recovery) ve pgBackRest

---

## Hangi Yedek Ne Zaman?

| | Mantıksal (`pg_dump`) | Fiziksel (base backup + WAL arşivi) |
| :--- | :--- | :--- |
| **Uygun olduğu iş** | Veri taşıma, sürüm yükseltme, tek tablo kurtarma | Üretimde felaket kurtarma |
| **Dönülebilen an** | Yalnızca yedeğin alındığı an | Base backup sonrasındaki herhangi bir an (PITR) |
| **Çok büyük veritabanı** | Alması ve yüklemesi saatler sürer | Disk hızıyla sınırlıdır |

**Örnek:** Her gece 02:00'de yalnızca `pg_dump` alıyorsanız ve sunucu 14:00'te bozulursa son **12 saatin** verisi kaybolur. Bu yüzden üretimde tek yedek olarak `pg_dump`'a güvenmeyin; WAL arşivlemesini açın ve pgBackRest veya Barman gibi bir araç kullanın.

---

## 1. Logical Backups (pg_dump ve pg_dumpall)

SQL komutları (`CREATE TABLE`, `COPY`, `INSERT INTO`...) şeklinde alınan mantıksal yedektir.

- **Kullanım:** Küçük/Orta ölçekli veritabanları, majör sürüm yükseltme (Major Upgrade - örn. PG 15 -> 17), veri aktarımı veya belirli tablo/şemaları taşımak için idealdir.
- **Çalışma Prensibi ve Kilitler:** `pg_dump`, yedek almaya başladığı anda veritabanının bir anlık görüntüsünü (snapshot) tek bir `REPEATABLE READ` transaction içinde dondurur. Yedeklenecek tablolarda **`ACCESS SHARE`** kilidi talep eder. Bu kilit okuma ve yazma (`SELECT`, `INSERT`, `UPDATE`, `DELETE`) işlemlerini **engellemez**; yalnızca tablo yapısını değiştirecek DDL (`ALTER TABLE`, `DROP TABLE`, `VACUUM FULL`) işlemlerini bekletir.
- **Dezavantaj:** Veri boyutu büyüdükçe (yüzlerce GB veya TB) veri yükleme (`RESTORE`) ve indekslerin baştan inşa süresi çok uzar. Incremental (fark) yedek alamaz.

### pg_dump Formatları ve Parametreleri

`pg_dump` varsayılan olarak verileri hızlı yükleme sağlayan `COPY` formatında üretir.

| Format | Parametre | Açıklama |
| :--- | :--- | :--- |
| **Plain Text** | `-F p` | Standart SQL metin dosyası. `psql` ile yüklenir. Sürüm kontrolüne atılabilir, ancak `pg_restore` ile seçici yüklenemez. |
| **Custom** | `-F c` | **Önerilen kurumsal format.** Otomatik sıkıştırılmış ikili (binary) formattır. Yalnızca `pg_restore` ile açılır; tablo ve şema bazında filtrelenebilir. |
| **Directory** | `-F d` | Çıktıyı bir dizin altına her tablo için ayrı dosyalar halinde yazar. `-j` parametresi ile **paralel yedekleme** destekler. |
| **Tar** | `-F t` | UNIX tar arşividir. Custom formata göre üstünlüğü yoktur, boyutu büyüktür ve paralel çalışamaz; kullanımı önerilmez. |

```bash
# 1. Custom Format ile tam veritabanı yedeği (-f veya >)
pg_dump -h localhost -U postgres -d e_commerce -F c -f /backup/ecommerce_$(date +%F).dump

# 2. Çok çekirdekli paralel yedek alma (Directory Format + 4 paralel süreç)
pg_dump -h localhost -U postgres -d e_commerce -F d -j 4 -f /backup/ecommerce_dir_backup

# 3. Belirli şemaları ve tabloları filtreleme (`*` ve `?` gibi desenler kullanılabilir)
# Sadece "crm" ve "accounting" şemaları
pg_dump -U postgres -d e_commerce -n 'crm' -n 'accounting' -F c -f /backup/crm_acc.dump

# Belirli bir tabloyu yedeğe dahil etme (-t) veya hariç tutma (-T)
pg_dump -U postgres -d e_commerce -t 'public.orders_*' -T 'public.orders_archive_*' -F c -f /backup/active_orders.dump

# 4. Geri yüklemeden önce mevcut nesneleri silme (--clean ve --if-exists)
# -F c / -F d yedeklerinde pg_dump bu seçeneği yok sayar; pg_restore'a verilir
pg_restore -U postgres -d e_commerce --clean --if-exists /backup/ecommerce.dump
```

---

### pg_dumpall: Küme Düzeyinde Mantıksal Yedek

`pg_dumpall`, kümedeki tüm veritabanlarını ve veritabanı bağımsız **global nesneleri** (kullanıcı rolleri, şifre hash'leri, yetkiler, tablespace tanımları) tek bir adımda yedekler.

> [!IMPORTANT]
> `pg_dump` kullanıcıları ve rolleri YEDEKLEMEZ! Tek bir veritabanını kurtarırken roller eksikse yükleme yetki hatalarıyla çöker. Bu yüzden global nesneleri ayrı almak zorunludur:
>
> ```bash
> # Sadece rolleri ve tablespace'leri (global nesneleri) metin olarak al
> pg_dumpall -U postgres -g > /backup/globals_$(date +%F).sql
> 
> # Ya da sadece rolleri almak için:
> pg_dumpall -U postgres -r > /backup/all_roles.sql
> 
> # Ya da sadece tablespace tanımları için:
> pg_dumpall -U postgres -t > /backup/all_tablespaces.sql
> ```
> 
> **En İyi Pratik:** `pg_dumpall` yalnızca düz metin (plain text) çıktısı verdiği için tüm kümenin büyük verisini onunla almak pratik değildir. Kurumsal yedekleme stratejisinde önce `pg_dumpall -g` ile global nesneler metin olarak saklanır; ardından her bir veritabanı `pg_dump -F c` ile ayrı ayrı sıkıştırılmış ikili formatta yedeklenir.

---

### pg_restore: Seçici ve Paralel Geri Yükleme

`-F c` veya `-F d` ile alınan yedekler `pg_restore` ile olağanüstü bir esneklikle yönetilir:

```bash
# 1. Yedeğin içindekileri yüklemeden listeleme / inceleme (-l)
pg_restore -l /backup/ecommerce.dump | less

# 2. Tam geri yükleme (-d hedef veritabanı)
pg_restore -U postgres -d new_db -v /backup/ecommerce.dump

# 3. Seçici geri yükleme: Sadece tek bir tabloyu veya şemayı yükleme
# -t yalnızca tabloyu getirir; indeksler, kısıtlar ve tetikleyiciler gelmez
pg_restore -U postgres -d new_db -t customers /backup/ecommerce.dump
pg_restore -U postgres -d new_db -n crm /backup/ecommerce.dump

# 4. Yalnızca Şema (-s) veya Yalnızca Veri (-a) yükleme
pg_restore -U postgres -d test_db --schema-only /backup/ecommerce.dump
pg_restore -U postgres -d test_db --data-only -t customers /backup/ecommerce.dump

# 5. PARALEL RESTORE (-j): Süreyi dramatik şekilde düşürür!
# Verileri ve ardından indeksleri aynı anda birden fazla paralel süreçle oluşturur
time pg_restore -U postgres -d new_db -j 4 /backup/ecommerce.dump
```

> [!NOTE]
> **Kazanç neye bağlı?** `-j` işleri tablo ve indeks düzeyinde böler. Çok tablolu veya çok indeksli veritabanlarında süre belirgin kısalır. Verinin çoğu tek bir büyük tablodaysa o tablonun verisini yine tek süreç yükler; yalnızca indeksler paralel kurulur.

---

## 2. Physical Backups (Fiziksel Yedekleme)

Veritabanının disk üzerindeki bloklarını ve dosyalarını (`base/`, `global/`, `pg_wal/`) bayt seviyesinde kopyalar.

### A. pg_basebackup
Canlı (Hot) çalışan veritabanında kesinti olmadan fiziksel tam yedek alır.
- **Avantaj:** Geri yükleme hızı disk I/O hızına bağlıdır; indeksleri sıfırdan hesaplamaz, doğrudan hazır açılır. Replikasyon slave kurulumunun ve PITR sürecinin temelidir.

```bash
# Standart Base Backup alma
# -h: Host, -D: Hedef klasör (boş olmalı)
# -F p: Düz dosya kopyası (veya -F t: tar formatı)
# -X stream: Yedekleme esnasında üretilen WAL dosyalarını eşzamanlı çek
# -c fast: Checkpoint'i anında tetikle (beklemesin)
# -P: İlerleme durumunu göster (Progress)
pg_basebackup -h 192.168.1.10 -U replicator -D /backup/base_$(date +%F) -F p -X stream -c fast -P

# Sıkıştırılmış tar çıktısı: base.tar.gz + pg_wal.tar.gz (bölüm 3'teki senaryo bunu kullanır)
pg_basebackup -h 192.168.1.10 -U replicator -D /backup/daily_backup -F t -z -c fast -P
```

### B. Dosya Sistemi Seviyesinde Yedekleme (File System Level) ve Riskleri
PostgreSQL veri dizinini (`$PGDATA`) doğrudan işletim sistemi komutlarıyla (`tar`, `cp`, `rsync`) kopyalamak mümkündür; ancak çok kritik kurallar vardır:

```bash
# Tehlikeli / Yanıltıcı Yöntem (PostgreSQL çalışırken ham tar almak):
tar -czvf /tmp/corrupted_pgdata.tar.gz /var/lib/postgresql/data/ # BOZUK VERİ RİSKİ!
```

> [!CAUTION]
> **Veri Bütünlüğü Uyarısı:**
> PostgreSQL bellekteki dirty buffer'ları sürekli diske yazar. Servis canlıyken düz `tar` veya `cp` komutu çalıştırılırsa, kopyalanan dosyaların bir kısmı sayfa yazımının ortasında (torn write) yakalanır ve yedek **tutarsız (inconsistent) ve açılamaz** hale gelir.
> 
> **Doğru Uygulama:**
> 1. Ya PostgreSQL servisi tamamen durdurulmalı (`systemctl stop postgresql` - Soğuk Yedek),
> 2. Ya da `pg_backup_start('etiket')` fonksiyonu çalıştırılıp dosya kopyalaması bittikten sonra `pg_backup_stop()` çağrılmalı ve ilgili aralıktaki tüm WAL dosyaları arşivlenmelidir (pg_basebackup bunu arka planda otomatik ve güvenli yapar).

### C. Artımlı Yedek (PG 17+)

PG 17'den itibaren `pg_basebackup` yalnızca değişen blokları alabilir. Önce sunucuda `summarize_wal = on` yapın (reload yeterli).

```bash
# Pazar: tam yedek
pg_basebackup -h 192.168.1.10 -U replicator -D /backup/pazar -c fast -P

# Pazartesi: tam yedekten sonra değişenler
pg_basebackup -h 192.168.1.10 -U replicator -D /backup/pazartesi -c fast -P \
  --incremental=/backup/pazar/backup_manifest

# Geri yükleme: zinciri tek bir tam yedekte birleştir (sıra: eskiden yeniye)
pg_combinebackup /backup/pazar /backup/pazartesi -o /var/lib/pgsql/17/data
```

> [!WARNING]
> Artımlı yedek tek başına açılmaz; zincirdeki **tüm** yedekler gerekir. Birini silerseniz sonrakiler de işe yaramaz.

---

## 3. Point-in-Time Recovery (PITR) - Zaman Makinesi

"Dün saat 14:35:00'daki veritabanı haline geri dönmek istiyorum." dediğinizde PITR kullanılır. Bunun için **Base Backup** + **WAL Archives** (Arşivlenmiş Loglar) gerekir.

**Nasıl çalışır?**

1. Belirli aralıklarla (örneğin haftada bir) tüm veri dizininin kopyası alınır: **base backup**.
2. Veritabanındaki her değişiklik 16 MB'lık **WAL** dosyalarına yazılır; dolan her dosya güvenli bir yere arşivlenir.
3. Kurtarırken base backup açılır, WAL'lar hedef ana kadar sırayla işletilir.

> [!WARNING]
> PITR **tüm kümeyi** geri alır: hedef andan sonra diğer tablolara yazılanlar da kaybolur. Yanlışlıkla silinen tek bir tablo için PITR'ı **ayrı bir sunucuda** yapın, tabloyu oradan `pg_dump -t` ile alıp canlı sisteme aktarın.

### Kurulum Adımları

#### Adım 1: Arşivlemeyi Aç (postgresql.conf)

```ini
# WAL Level Configuration
wal_level = replica             # minimal | replica | logical
# minimal: Sadece crash recovery
# replica: Streaming replication (önerilen, varsayılan)
# logical: Logical replication + CDC

# Archive Mode
archive_mode = on               # Arşivlemeyi başlat
archive_timeout = 300           # 5 dakikada bir zorla arşivle (Optional)

# Archive Command Examples
# Lokal (test için)
archive_command = 'test ! -f /backup/wal/%f && cp %p /backup/wal/%f'

# Uzak sunucuya rsync
# archive_command = 'rsync -a %p backup-server:/wal_archive/%f'

# Kompresyonlu (gzip)
# archive_command = 'gzip < %p > /backup/wal/%f.gz'

# Production (S3 ile - wal-g kullanarak)
# archive_command = 'wal-g wal-push %p'

# WAL Compression (lz4 ve zstd seçenekleri PG 15+; öncesinde yalnızca on/off)
wal_compression = zstd          # on | off | pglz | lz4 | zstd
# Disk I/O azalır, CPU biraz artar (önerilen: zstd)

# WAL segment boyutu varsayılan 16 MB'tır; yalnızca küme kurulurken seçilir
# (initdb --wal-segsize). Mevcut değer: SHOW wal_segment_size;
```

> [!TIP]
> **archive_command Test:** Komutunuza `|| true` ekleyerek hataları yutmayın! PostgreSQL hata alırsa arşivleme durur ve WAL segmentleri dolar.

#### Adım 2: PITR Recovery Target Options

PostgreSQL'e "nereye kadar" geri yükleme yapacağını söylersiniz.

```bash
# recovery.signal dosyası oluştur (PG 12+)
touch /var/lib/pgsql/16/data/recovery.signal

# postgresql.auto.conf veya postgresql.conf'a ekle
```

**Recovery Target Seçenekleri** (1-5 arasından **yalnızca birini** yazın; birden fazlası varsa sunucu açılmaz):

```ini
# 1. Zamana Göre (En Yaygın)
recovery_target_time = '2024-02-09 14:35:00+03'
# Belirtilen zamana kadar replay et, sonra dur

# 2. Transaction ID'ye Göre
recovery_target_xid = '987654321'
# İlgili XID commit edilene kadar

# 3. LSN'ye Göre (Log Sequence Number - PG 10+)
recovery_target_lsn = '0/3000000'
# Belirli bir WAL konumuna kadar

# 4. Named Restore Point
recovery_target_name = 'before_migration'
# Önceden oluşturulmuş restore point:
# SELECT pg_create_restore_point('before_migration');

# 5. İlk Tutarlı Noktada Dur
recovery_target = 'immediate'
# Base backup'tan sonraki ilk tutarlı halde dur

# 6. Recovery Sonrası Davranış
recovery_target_action = 'promote'  # promote | pause | shutdown
# promote: Otomatik olarak primary'ye geç (önerilen)
# pause: Manuel müdahale için bekle
# shutdown: Kapat (manuel restart gerekir)

# 7. Recovery Timeline
recovery_target_timeline = 'latest'  # latest | 1 | 2 | 3...
# Çoklu recovery sonrası timeline seç

# 8. Inclusive/Exclusive
recovery_target_inclusive = true  # true | false
# true: Hedef transaction dahil
# false: Hariç
```

#### Adım 3: Geri Yükleme (Recovery) Senaryosu

Diyelim ki birisi yanlışlıkla `DROP TABLE customers` çalıştırdı.

**Test Senaryosu:**

```bash
# 1. Hata öncesi restore point oluştur (gelecekte kullanmak için)
# ÖN KOŞUL: Base backup bu noktadan ÖNCE alınmış olmalıdır
psql -c "SELECT pg_create_restore_point('before_drop');"

# 2. Hata yap (test)
psql -c "DROP TABLE customers;"

# Son WAL segmentini kapatıp arşive gönder ve arşivlendiğini doğrula
psql -c "SELECT pg_switch_wal();"
psql -c "SELECT last_archived_wal, last_archived_time, failed_count FROM pg_stat_archiver;"

# 3. PostgreSQL'i durdur
systemctl stop postgresql-16

# 4. Veri dizinini kenara al (SİLMEYİN: arşivlenmemiş son WAL'lar burada olabilir)
mv /var/lib/pgsql/16/data /var/lib/pgsql/16/data.backup

# 5. Boş veri dizinini doğru sahiplik ve izinle (0700) oluştur, base backup'ı aç
# (pg_basebackup -F t -z çıktısı: base.tar.gz + pg_wal.tar.gz)
install -d -m 0700 -o postgres -g postgres /var/lib/pgsql/16/data
tar -xzf /backup/daily_backup/base.tar.gz   -C /var/lib/pgsql/16/data
tar -xzf /backup/daily_backup/pg_wal.tar.gz -C /var/lib/pgsql/16/data/pg_wal

# 6. WAL arşivini kopyala (erişilebilir olmalı)
# Eğer archive_command S3'e yazıyorsa restore_command S3'ten okur

# 7. recovery.signal + postgresql.auto.conf oluştur
touch /var/lib/pgsql/16/data/recovery.signal
cat >> /var/lib/pgsql/16/data/postgresql.auto.conf << EOF
restore_command = 'cp /backup/wal/%f %p'
recovery_target_name = 'before_drop'
recovery_target_action = 'promote'
EOF
chown -R postgres:postgres /var/lib/pgsql/16/data

# 8. Servisi başlat
systemctl start postgresql-16

# 9. Logları izle
tail -f /var/lib/pgsql/16/data/log/postgresql-*.log
# "database system is ready to accept connections" mesajını bekle

# 10. Verify
psql -c "SELECT count(*) FROM customers;"  # Tablonun geri geldiğini doğrula
```

> [!CAUTION]
> **PITR Production Checklist:**
>
> - Restore test'i mutlaka yapın (ayda bir)
> - WAL arşivinin disk dolmamasını izleyin
> - `archive_command` failure alarm kurun
> - Base backup + WAL arşivini farklı storage'larda tutun (DR için)

#### Adım 4: Kurtarma Tatbikatı ve Doğrulama (DR Drill)

Felaket senaryolarına hazır olmak için periyodik olarak ayrı bir test ortamında PITR prosedürünü uygulayın:

```ini
# postgresql.auto.conf (veya postgresql.conf)
restore_command = 'cp /backup/wal/%f %p'
recovery_target_time = '2024-05-18 14:34:59'
recovery_target_action = 'promote'
```

Servis başlatıldığında PostgreSQL WAL loglarını belirtilen hedef zamana kadar oynatacak, ardından veritabanını okuma/yazma modunda açacaktır. Log dosyasında `starting point-in-time recovery to ...`, `recovery stopping before ...` ve sonrasında `database system is ready to accept connections` satırlarını kontrol edin.

---

## 4. Kurumsal Yedekleme Araçları: pgBackRest vs Barman

Manuel bash scriptleri veya çıplak `pg_basebackup` yerine, kurumsal (Enterprise) ortamlarda yedekleme yaşam döngüsünü, katalog yönetimini ve PITR süreçlerini otomatikleştiren iki lider açık kaynak araç kullanılır: **pgBackRest** ve **Barman (Backup and Recovery Manager)**.

### a. pgBackRest
C diliyle sıfırdan yazılmış, olağanüstü performanslı modern endüstri standardı:
- **Delta Restore:** Geri yükleme sırasında mevcut veri dizinindeki sağlam dosyaları tekrar kopyalamaz; yalnızca farklı olanları yazar. Terabaytlarca veritabanını saatler yerine dakikalar içinde ayağa kaldırır.
- **Doğrudan Bulut Entegrasyonu:** AWS S3, Google Cloud Storage, Azure Blob gibi nesne depolarına yerel (native) ve şifreli (AES-256) olarak paralel yazar.
- **Paralel Çalışma (Çok Süreçli):** Sıkıştırma ve transfer işlemlerini birden çok CPU çekirdeğine dağıtır.

### b. Barman (Backup and Recovery Manager)
2ndQuadrant (EDB) tarafından geliştirilen ve özellikle merkezi yedek sunucusu mimarisinde yaygın kullanılan Python tabanlı araç:
- **Merkezi Yedekleme Sunucusu:** Tek bir Barman sunucusu ağ üzerindeki onlarca farklı PostgreSQL kümesini yönetebilir.
- **İki Farklı Çalışma Modu:**
  - *Streaming Mode:* `pg_receivewal` kullanarak WAL kayıtlarını ağ üzerinden streaming replikasyon protokolüyle anlık çeker. Veri kaybı sıfıra yaklaşır; tam `RPO=0` için senkron replikasyon ayarı gerekir.
  - *Rsync/SSH Mode:* SSH üzerinden rsync ve hard-link kullanarak veritabanının artımlı (incremental) kopyalarını saklar.

### c. pgBackRest vs Barman Karşılaştırması

| Özellik / Kriter | pgBackRest | Barman |
| :--- | :--- | :--- |
| **Geliştirildiği Dil** | C (En yüksek I/O performansı) | Python |
| **Delta Restore Yeteneği** | Var (Çok Hızlı) | Rsync yöntemiyle var |
| **Bulut Nesne Depolama (S3/GCS/Azure)** | Doğrudan yerel entegrasyon | `barman-cloud-*` komutlarıyla |
| **WAL Arşivleme Yöntemi** | `archive_command` ile push | `pg_receivewal` (streaming) veya SSH |
| **Yedek Doğrulama (Checksums)** | Sayfa düzeyinde checksum | `barman verify-backup` (`pg_verifybackup` ile) |
| **Mimari Tercih** | Dedicated sunucu veya doğrudan DB node | Genellikle ayrı bir merkezi yedek sunucusu |

> [!TIP]
> **Hangi Aracı Seçmelisiniz?**
> - Veri hacminiz terabaytlar seviyesindeyse, Kubernetes/Cloud kullanıyorsanız ve kurtarma sürenizi (RTO) en aza indirmek istiyorsanız **pgBackRest** bir numaralı tercihtir.
> - On-premise veri merkezinde tek bir sunucudan çok sayıda bağımsız sanal makineyi merkezi olarak yedeklemek ve `pg_receivewal` ile streaming WAL toplamak istiyorsanız **Barman** güçlü bir alternatiftir.

---

### d. Uygulamalı pgBackRest Kurulum ve PITR Rehberi

Aşağıda **DB Sunucusu** (`192.168.1.10`) ile bağımsız **Yedek Sunucusu** (`192.168.1.20`) arasındaki üretim mimarisi adım adım verilmiştir. Önce `pgbackrest` paketini **iki sunucuya da aynı sürümde** kurun:

```bash
sudo apt install pgbackrest     # RHEL / Rocky Linux: sudo dnf install pgbackrest
```

#### 1. Karşılıklı Parolasız SSH Yetkilendirmesi
pgBackRest'in iki sunucu arasında güvenli veri ve komut taşıması için `postgres` sistem kullanıcısı düzeyinde anahtar tabanlı SSH gerekir:

```bash
# Hem DB hem Yedek sunucusunda 'postgres' kullanıcısıyla:
su - postgres
ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519

# Her sunucudaki ~/.ssh/id_ed25519.pub içeriğini DİĞER sunucunun
# ~/.ssh/authorized_keys dosyasına ekleyin (iki yönde de gerekir), sonra:
chmod 600 ~/.ssh/authorized_keys
```

#### 2. `/etc/pgbackrest.conf` Yapılandırması

*Yedek Sunucusunda (`192.168.1.20`):*
```ini
[global]
repo1-path=/var/lib/pgbackrest
repo1-retention-full=2
process-max=4
log-level-console=info
log-level-file=detail

[prod_cluster]
pg1-path=/var/lib/postgresql/16/main
pg1-host=192.168.1.10
pg1-host-user=postgres
```

*Veritabanı Sunucusunda (`192.168.1.10`):*
```ini
[global]
repo1-host=192.168.1.20
repo1-host-user=postgres
log-level-console=info

[prod_cluster]
pg1-path=/var/lib/postgresql/16/main
```

#### 3. PostgreSQL Arşivleme Ayarları (`postgresql.conf` veya `ALTER SYSTEM`)
```sql
ALTER SYSTEM SET archive_mode = 'on';
ALTER SYSTEM SET archive_command = 'pgbackrest --stanza=prod_cluster archive-push %p';
ALTER SYSTEM SET wal_level = 'replica';
ALTER SYSTEM SET max_wal_senders = 10;
```
*Ayarların geçerli olması için PostgreSQL servisini yeniden başlatın (`systemctl restart postgresql`).*

#### 4. Stanza Oluşturma ve Sağlık Kontrolü
Yedek sunucusunda stanza'yı başlatıp WAL aktarım hattını test edin:

```bash
# Stanza metadata'sını oluştur
pgbackrest --stanza=prod_cluster stanza-create

# Bağlantı ve arşivleme testi (OK dönmeli)
pgbackrest --stanza=prod_cluster check
```

#### 5. Yedek Alma ve Cron Otomasyonu
```bash
# Manuel Tam (Full) Yedek:
pgbackrest --stanza=prod_cluster --type=full backup

# Cron Tanımı (/etc/cron.d/pgbackrest):
# Her Pazar gece 02:00'de Full Yedek, diğer günler Diff Yedek:
0 2 * * 0 postgres pgbackrest --stanza=prod_cluster --type=full backup
0 2 * * 1-6 postgres pgbackrest --stanza=prod_cluster --type=diff backup
```

#### 6. pgBackRest ile Felaketten Kurtarma (PITR)
Bir veri kaybı veya yanlış tablo silinmesi anında zaman hedefli geri yükleme yapılır. `restore` komutu yedek sunucusunda değil, **veritabanı sunucusunda** ve `postgres` kullanıcısıyla çalıştırılır:

```bash
# 1. DB sunucusunda PostgreSQL servisini durdurun
# Veri dizinini SİLMEYİN: --delta mevcut dosyaları karşılaştırır, yalnızca farklı olanları yazar
systemctl stop postgresql

# 2. Hedef zamana (Time Target) PITR Restore başlatın:
sudo -u postgres pgbackrest --stanza=prod_cluster \
  --delta \
  --type=time \
  --target="2026-09-14 12:45:00+03" \
  --target-action=promote \
  restore

# 3. PostgreSQL'i başlatın
systemctl start postgresql
```

---

## 5. Backup Verification (Yedek Doğrulama)

**Kritik Kural:** Test edilmemiş yedek, yedek değildir!

### pg_verifybackup (PostgreSQL 13+)

```bash
# Düz formatta (-F p) alınmış base backup'ı doğrula
pg_verifybackup /backup/base_2026-09-14

# Çıktı:
# backup successfully verified
# veya hata mesajı
```

> [!NOTE]
> `pg_verifybackup`, PostgreSQL 17 ve öncesinde yalnızca **düz formattaki** (`-F p`) yedekleri doğrular. Tar yedekleri (`-F t`) önce bir dizine açılmalıdır. PostgreSQL 18 tar yedeklerini de okur, ancak bu durumda WAL denetimi `-n` (`--no-parse-wal`) ile atlanmalıdır.

### Mantıksal Bozulma Denetimi: `amcheck`

`pg_verifybackup` dosyaların değişmediğini gösterir, içeriğin sağlam olduğunu göstermez. `pg_amcheck` tabloları ve B-Tree indekslerini denetler; geri yüklenen test kopyasında çalıştırın. Standby salt okunurdur; orada çalıştıracaksanız eklentiyi primary'de kurun ve `--install-missing` yazmayın:

```bash
pg_amcheck -d mydb --install-missing --heapallindexed -j 4
# Çıktı yoksa sorun bulunmamıştır
```

### Restore Testi (Aylık Yapılmalı)

> [!CAUTION]
> Test, **eldeki yedek dosyasından** yapılmalıdır. Canlı sunucudan `pg_basebackup` ile yeni kopya almak yedeği test etmez: arşivdeki yedek bozuk olsa bile böyle bir test başarılı görünür.

```bash
# Ayrı bir test sunucusunda, 'postgres' kullanıcısıyla çalıştırın.

# 1. Saklanan yedeği test dizinine kopyala (düz format, -X stream ile alınmış)
install -d -m 0700 /test/restore_test
cp -a /backup/base_2026-09-14/. /test/restore_test/

# 2. Test kopyasını başlat
# archive_mode=off ŞART: yoksa test kopyası üretimin WAL arşivine yazabilir!
pg_ctl -D /test/restore_test -w -o "-p 5433 -c archive_mode=off" start

# 3. Veritabanına bağlan ve kontrol et
psql -h localhost -p 5433 -U postgres -d mydb -c "SELECT COUNT(*) FROM critical_table;"

# 4. Test kopyasını durdur ve temizle
pg_ctl -D /test/restore_test -w stop
rm -rf /test/restore_test
```

### Backup Monitoring (pg_stat_archiver)

```sql
-- WAL arşivleme durumunu kontrol et
SELECT 
    archived_count,
    last_archived_wal,
    last_archived_time,
    failed_count,
    last_failed_wal,
    last_failed_time
FROM pg_stat_archiver;

-- last_failed_time > last_archived_time ise şu anda arşivleme sorunu var!
-- failed_count birikimli sayaçtır; geçmişte kalmış hataları da sayar.
```

### Otomatik Yedek Testi (Cron Script)

```bash
#!/usr/bin/env bash
# /usr/local/bin/test_backup.sh
# Test sunucusunda 'postgres' kullanıcısıyla çalışır. Düz format (-F p -X stream) yedek bekler.
set -Eeuo pipefail

BACKUP_DIR="/backup/latest"          # Saklanan son yedek (veya ona giden sembolik bağ)
TEST_PORT=5433
TEST_DB="mydb"
TEST_QUERY="SELECT count(*) FROM critical_table;"
TEST_DIR="$(mktemp -d /test/restore_test.XXXXXX)"   # Yedek boyutu kadar boş alan gerekir

cleanup() {
    pg_ctl -D "$TEST_DIR" -w -m immediate stop >/dev/null 2>&1 || true
    rm -rf -- "$TEST_DIR"
}
trap cleanup EXIT

# 1. Yedek dosyalarının bütünlüğünü doğrula
pg_verifybackup "$BACKUP_DIR"

# 2. Saklanan yedeği test dizinine kopyala
cp -a "$BACKUP_DIR"/. "$TEST_DIR"/
chmod 0700 "$TEST_DIR"

# 3. Başlat (archive_mode=off: üretim arşivine yazmasın)
pg_ctl -D "$TEST_DIR" -w -o "-p $TEST_PORT -c archive_mode=off" -l "$TEST_DIR/restore_test.log" start

# 4. Gerçek bir tabloyu sorgula; satır yoksa testi başarısız say
ROWS="$(psql -X -h localhost -p "$TEST_PORT" -U postgres -d "$TEST_DB" -v ON_ERROR_STOP=1 -At -c "$TEST_QUERY")"
[ "$ROWS" -gt 0 ] || { echo "HATA: kritik tablo boş!" >&2; exit 1; }

echo "Yedek doğrulandı: ${ROWS} satır okundu."
```

> [!NOTE]
> - Bu test base backup'ı doğrular, WAL arşivini doğrulamaz. Arşivi sınamak için ayrıca bölüm 3'teki PITR tatbikatını yapın.
> - Kümede harici tablespace varsa `cp -a` sembolik bağları aynen kopyalar ve test kopyası yedeğin kendi dosyalarına yazar. Bu durumda `pg_tblspc/` altındaki bağları başlatmadan önce ayrı kopyalara yönlendirin.
