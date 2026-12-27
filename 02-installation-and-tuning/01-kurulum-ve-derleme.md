# Kurulum ve OS Optimizasyonu (Production Tuning)

PostgreSQL'in üretim ortamlarında (Production) en iyi pratiklerle nasıl kurulacağını ve optimize edileceğini anlatan ana rehber.

> [!WARNING]
> Varsayılan işletim sistemi depolarındaki paketler genellikle eskidir. Her zaman resmi **PGDG (PostgreSQL Global Development Group)** depolarını kullanın.

---

## 1. İşletim Sistemi Hazırlığı (OS Tuning)

PostgreSQL kurulmadan önce, işletim sistemi seviyesinde yapılması gereken kritik ayarlar vardır. Etkileri donanıma ve iş yüküne göre değişir; değişiklikleri tek tek yapıp ölçün.

### a. Disable Transparent Huge Pages (THP)

Linux'un varsayılan bellek yönetim özelliği olan THP, veritabanı iş yükleri için **zararlıdır** ve performans dalgalanmalarına (jitter) neden olur. Kapatılması gerekir.

```bash
# Geçici çözüm (Reboot edince gider)
echo never | sudo tee /sys/kernel/mm/transparent_hugepage/enabled
echo never | sudo tee /sys/kernel/mm/transparent_hugepage/defrag

# Kalıcı çözüm (RHEL / Rocky), sonra reboot:
sudo grubby --update-kernel=ALL --args="transparent_hugepage=never"

# Kalıcı çözüm (Debian / Ubuntu): /etc/default/grub dosyasında GRUB_CMDLINE_LINUX satırına
# transparent_hugepage=never ekleyin, sonra: sudo update-grub ve reboot
```

> [!TIP]
> **THP vs Standard Huge Pages:** Transparent Huge Pages (THP) kapatılmalıdır, ancak performans için **Standard Huge Pages** (`vm.nr_hugepages`) kullanılabilir. Bu, belleği statik olarak ayırır ve TLB (Translation Lookaside Buffer) maliyetini düşürür. Bu ileri seviye bir ayardır ve RAM miktarına göre hesaplanmalıdır.

### b. Swappiness Ayarı

Veritabanı sunucularının diske swap yapmasını (belleği diske taşımasını) istemeyiz. Varsayılan değer (60) çok agresiftir.

```bash
# /etc/sysctl.conf dosyasına ekleyin:
vm.swappiness = 1
# (0 yapmayın, kernel OOM Killer tetikleyebilir. 1 veya 10 güvenlidir.)
# sysctl ayarlarını (bu bölümün tamamı) reboot etmeden uygulamak için: sudo sysctl --system
```

### c. Dosya Tanımlayıcı (File Descriptor) Limitleri

PostgreSQL çok sayıda dosya açar. Varsayılan limit (1024) yetersizdir.

```bash
# /etc/security/limits.conf dosyasına ekleyin:
postgres soft nofile 65536
postgres hard nofile 65536
```

> [!IMPORTANT]
> `limits.conf` yalnızca oturum açan kullanıcılara uygulanır, **systemd servislerine uygulanmaz**. Servis için `systemctl edit postgresql-18` ile şunu ekleyin ve servisi yeniden başlatın:
>
> ```ini
> [Service]
> LimitNOFILE=65536
> ```

### d. NUMA Mimarisi ve Çekirdek Dengeleme Ayarları

Çok soketli fiziksel sunucularda her CPU soketinin kendine ait yerel belleği (NUMA node) bulunur. Bir CPU çekirdeği diğer soketin belleğine eriştiğinde bellek gecikmesi ciddi oranda artar. Ayrıca Linux çekirdeğinin otomatik NUMA dengelemesi veritabanlarında beklenmedik takılmalara (jitter) ve gereksiz swap kullanımına neden olabilir.

```bash
# /etc/sysctl.d/99-postgresql.conf dosyasına ekleyin:

# 1. Otomatik NUMA dengelemeyi kapatın (Veritabanı için zararlıdır)
kernel.numa_balancing = 0

# 2. Bölge geri kazanımını devre dışı bırakın (Uzak node'dan bellek tahsisini yerel disk temizliğine tercih et)
vm.zone_reclaim_mode = 0
```

> [!TIP]
> **PostgreSQL Sürecini Interleave Modda Çalıştırma:**
> Bellek dağılımını tüm NUMA node'larına eşit yaymak için systemd servis tanımında `numactl --interleave=all` kullanılabilir:
> ```bash
> # systemctl edit postgresql-16
> [Service]
> ExecStart=
> ExecStart=/usr/bin/numactl --interleave=all /usr/pgsql-16/bin/postgres -D ${PGDATA}
> ```

### e. Kirli Bellek ve Checkpoint I/O Patlamaları (Dirty Memory Tuning)

Linux'ta varsayılan `vm.dirty_ratio` ve `vm.dirty_background_ratio` yüzdelik olarak çalışır. Yüksek RAM'e (örneğin 256 GB veya 512 GB) sahip sunucularda %10'luk bir kirli bellek bile 25-50 GB kirli verinin RAM'de birikmesi ve Checkpoint anında diske devasa bir I/O dalgasıyla boşaltılarak sistemin donması anlamına gelir.

Bu patlamayı önlemek için yüzdelik yerine bayt bazlı sabit limitler belirleyin:

```bash
# /etc/sysctl.d/99-postgresql.conf

# Arka plandaki flush sürecini erken başlat (örn: 64 MB veya 128 MB)
vm.dirty_background_bytes = 67108864

# Senkron diske yazma sınırını makul bir seviyede tut (örn: 512 MB veya 1 GB)
vm.dirty_bytes = 536870912
```

### f. Disk I/O Zamanlayıcısı (I/O Scheduler) ve Mount Parametreleri

Veritabanı sunucularında disk okuma/yazma kuyruk yönetimi doğrudan sorgu gecikmesini belirler:

- **NVMe / Hızlı SSD Diskler:** Modern PCIe NVMe diskler kendi dahili denetleyicilerine sahiptir; Linux çekirdeğinin kuyruk sıralaması yapması ekstra CPU yüküdür. Scheduler **`none`** olmalıdır.
- **SATA / SAS SSD Diskler:** **`mq-deadline`** tercih edilmelidir.
- **Dönen Manyetik Diskler (HDD):** **`bfq`** veya **`mq-deadline`** (eski `deadline`, modern çekirdeklerde kaldırıldı).

```bash
# NVMe disk için kontrol et ve uygula:
cat /sys/block/nvme0n1/queue/scheduler
echo none | sudo tee /sys/block/nvme0n1/queue/scheduler
```

**Dosya Sistemi Mount Parametreleri (`/etc/fstab`):**
- `noatime`: Dosyaların her okunduğunda son erişim zamanının (access time) diske yazılmasını engeller. Linux'un varsayılanı `relatime` bu yazmaları zaten büyük ölçüde azaltır; `noatime` tamamen kaldırır. `$PGDATA` için güvenle kullanılabilir.
- `nobarrier`: **Kullanmayın.** XFS'ten kaldırıldı (Linux 4.19+); `fstab`'da kalırsa disk bağlanamaz. Pil korumalı önbelleği olan denetleyiciler bariyeri zaten hızlı karşılar.

```ini
# /etc/fstab örneği:
UUID=xxxx-xxxx /var/lib/pgsql xfs noatime,nodiratime,logbufs=8,logbsize=256k 0 0
```

### g. CPU Güç Yönetimi ve Scaling Governor

Kurumsal sunucularda işlemciler varsayılan olarak "powersave" veya dinamik güç tasarrufu modunda açılabilir. Bu durum, anlık sorgu patlamalarında CPU frekansının yükselmesinde mikro gecikmelere (frequency ramping latency) yol açar.

```bash
# Tüm çekirdekleri en yüksek performans moduna kilitleyin:
for CPU in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    echo performance | sudo tee $CPU
done

# Red Hat / Rocky Linux üzerinde tuned profili ile kalıcı kılma:
sudo tuned-adm profile throughput-performance
```

---

## 2. Kurulum

PostgreSQL'i dağıtımınızın paket yöneticisiyle, PGDG deposundan kurun. Adımlar RHEL / Rocky / AlmaLinux ile Debian / Ubuntu için farklıdır; ikisi de bu klasörde ayrı dosyada anlatılır.

---

## 3. İlk Konfigürasyon (postgresql.conf)

Kurulum sonrası varsayılan ayarlar çok muhafazakardır (128MB shared buffer gibi).

**Dosya Yolu:**

- RHEL: `/var/lib/pgsql/18/data/postgresql.conf`
- Debian: `/etc/postgresql/18/main/postgresql.conf`

### Temel Ayarlar

1. **Bağlantı Ayarları:**

    ```ini
    listen_addresses = '*'          # Dışarıdan bağlantı kabul et (Güvenlik pg_hba.conf ile sağlanır)
    max_connections = 200           # Çok yüksek yapmayın. 1000+ bağlantı için PgBouncer kullanın.
    ```

    > [!NOTE]
    > **ICU Collations:** İşletim sistemi güncellemelerinin (glibc) sıralamayı (ORDER BY) bozmasını engellemek için "ICU" provider kullanabilirsiniz. ICU da sürüm değiştirebilir; yükseltmeden sonra `collation version mismatch` uyarısı gelirse ilgili indeksleri `REINDEX` edin, ardından `ALTER DATABASE ... REFRESH COLLATION VERSION` çalıştırın. PG 17+ ile gelen `builtin` provider (`C.UTF-8`) işletim sisteminden bağımsızdır, ancak dile özgü sıralama yapmaz.
    > `initdb --locale-provider=icu --icu-locale=tr-TR` (PG 15+)

2. **Bellek Ayarları (16GB RAM'li sunucu için örnek):**

    ```ini
    shared_buffers = 4GB            # Toplam RAM'in %25'i
    work_mem = 16MB                 # Sorgu/Bağlantı başına. Çok arttırmayın!
    maintenance_work_mem = 1GB      # Bakım işlemleri için.
    effective_cache_size = 12GB     # OS File Cache + Shared Buffers (Toplam RAM'in %75'i)
    ```

3. **Checkpoint ve WAL:**

    ```ini
    wal_level = replica             # Replikasyon için gerekli
    min_wal_size = 1GB
    max_wal_size = 4GB
    checkpoint_completion_target = 0.9  # I/O yükünü zamana yayar (Daha pürüzsüz performans)
    ```

4. **SSD Optimizasyonu:**

    ```ini
    random_page_cost = 1.1          # SSD için 1.1, HDD için 4.0 varsayılır. Sorgu planlayıcıyı etkiler.
    ```

> [!TIP]
> Sunucunuzun RAM ve CPU özelliklerine göre otomatik config üretmek için **PGTune** (<https://pgtune.leopard.in.ua/>) aracını kullanabilirsiniz.

---

## 4. Ağ ve Erişim Güvenliği (pg_hba.conf)

Bu dosya, "Kim, Nereden, Hangi Veritabanına, Nasıl" bağlanabilir sorusunun cevabıdır.

**Dosya Yolu:**

- RHEL: `/var/lib/pgsql/18/data/pg_hba.conf`
- Debian: `/etc/postgresql/18/main/pg_hba.conf`

**Örnek Konfigürasyon:**

```bash
# TÜR     DB        USER      ADRES           YÖNTEM

# 1. Local bağlantılar (Sunucu içinden - unix socket)
local   all       postgres                  peer    # Linux kullanıcısı ile eşleşme (Şifresiz, güvenli)
local   all       all                       scram-sha-256

# 2. Remote bağlantılar (Uygulama Sunucuları - IPv4)
host    app_db    app_user  10.0.0.50/32    scram-sha-256

# 3. Yönetim bağlantıları (Admin VLAN)
host    all       admin     192.168.1.0/24  scram-sha-256

# 4. Geri kalan herkesi REDDET (Best Practice: Açıkça belirtmeseniz de varsayılan davranıştır ama görünür olması iyidir)
# host    all       all       0.0.0.0/0       reject
```

> [!IMPORTANT]
> `trust` yöntemini **ASLA** production ortamında kullanmayın. Şifresiz erişim verir.
> `md5` yerine `scram-sha-256` kullanın. `md5` PG 18'de kullanımdan kaldırılacak (deprecated) ilan edildi; PG 19 her MD5 girişinde uyarı verir.

---

## 5. Değişiklikleri Uygulama

Ayarları yaptıktan sonra servisi yeniden başlatın veya reload edin.

```bash
# Reload (Bağlantıları kesmez, çoğu ayar için yeterli)
sudo systemctl reload postgresql-18  # RHEL
sudo systemctl reload postgresql     # Debian

# Restart (Bağlantıları keser, bazı ayarlar için gerekli)
sudo systemctl restart postgresql-18 # RHEL
sudo systemctl restart postgresql    # Debian
```

---

## 6. Tablespace Yönetimi (İsteğe Bağlı)

Tablespace, verileri farklı disklerde saklamanızı sağlar. Örneğin, sıcak verileri SSD'de, arşiv verileri HDD'de tutabilirsiniz.

```sql
-- 1. Disk üzerinde dizin oluştur
-- mkdir -p /mnt/fast_ssd/pg_tablespace
-- chown postgres:postgres /mnt/fast_ssd/pg_tablespace

-- 2. Tablespace oluştur
CREATE TABLESPACE fast_storage LOCATION '/mnt/fast_ssd/pg_tablespace';

-- 3. Yeni tablo oluştururken kullan
CREATE TABLE critical_data (
    id SERIAL PRIMARY KEY,
    data TEXT
) TABLESPACE fast_storage;

-- 4. Var olan tabloyu taşı
ALTER TABLE my_table SET TABLESPACE fast_storage;

-- 5. Tüm tablespace'leri listele
\db+
```

> [!WARNING]
> Tablespace dizinini silmek veya mount edilen diski çıkarmak, PostgreSQL'in çökmesine yol açar. Mutlaka yedekleme stratejinize tablespace'leri de dahil edin.

---

## 7. Örnek Veri Seti Kurulumu (Pagila / DVD Rental)

SQL sorgularını, View'ları ve performans testlerini kendi bilgisayarınızda denemek için **Pagila** (PostgreSQL için DVD Rental) örnek veri setini kurmanız tavsiye edilir.

### Kurulum Adımları

1. **Veritabanını Oluşturun:**
   ```bash
   createdb pagila
   ```

2. **Pagila SQL Dosyasını İndirin:**
   ```bash
   wget https://raw.githubusercontent.com/devrimgunduz/pagila/master/pagila-schema.sql
   wget https://raw.githubusercontent.com/devrimgunduz/pagila/master/pagila-insert-data.sql
   ```

3. **Verileri İçeri Aktarın:**
   ```bash
   psql -d pagila -f pagila-schema.sql
   psql -d pagila -f pagila-insert-data.sql
   ```

Artık `psql -d pagila` komutu ile veritabanına bağlanıp `\dt` yazarak tabloları (film, actor, inventory, vb.) görebilirsiniz.
