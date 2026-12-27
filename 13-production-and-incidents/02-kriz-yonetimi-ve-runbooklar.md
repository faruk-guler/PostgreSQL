# Kriz Yönetimi: DBA Acil Müdahale Senaryoları (Runbooks)

> **Bölüm Kapsamı:** Üretim (production) ortamında karşılaşılan saniyelik kriz anlarında soğukkanlılıkla yapılması gereken acil durum (runbook) prosedürleri.

---

## Veritabanı Sorun Giderme (Troubleshooting) Karar Ağacı

Kriz anında sorunun kaynağını hızlıca tespit etmek için aşağıdaki karar ağacını takip edebilirsiniz:

```mermaid
graph TD
    Start((Kriz Başlangıcı)) --> Q1{Veritabanı<br>Ayakta mı?}
    
    %% DB DOWN BRANCH
    Q1 -->|"Hayır (Down)"| Q2{Loglarda<br>Ne Yazıyor?}
    Q2 -->|PANIC / No Space| A1[Disk %100 Doldu<br>WAL Panic]
    Q2 -->|OOM Killer| A2[Out of Memory<br>RAM Tükendi]

    
    A1 --> R1("Runbook 1'e Git")
    A2 --> R4("Runbook 4'e Git")

    %% DB UP BRANCH
    Q1 -->|"Evet (Up)"| Q3{Uygulama<br>Bağlanabiliyor mu?}
    Q3 -->|"Hayır (Timeout/Limit)"| A4[Bağlantı Patlaması<br>Max_Connections]
    A4 --> R3("Runbook 3'e Git")
    Q3 -->|"Evet ama yazmalar reddediliyor"| A3[XID Wraparound<br>Transaction Sınırı]
    A3 --> R2("Runbook 2'ye Git")
    
    Q3 -->|Evet ama Yavaş| Q4{CPU mu I/O mu<br>Tükendi?}
    Q4 -->|CPU %100| A5[Eksik İndeks<br>Kötü Sorgu<br>Loop]
    Q4 -->|Disk I/O %100| A6[Sürekli Seq Scan<br>Autovacuum Bloat]
    Q4 -->|Normal| A7[Lock / Deadlock<br>Beklemesi]
    
    A5 --> S1(pg_stat_statements İncele)
    A6 --> S2(VACUUM / Index Optimize Et)
    A7 --> S3(pg_locks İncele)
```

---

## 1. Disk %100 Doldu ve PostgreSQL Durdu (WAL Panic)

PostgreSQL'in kurulu olduğu disk (genellikle `/var/lib/postgresql`) veya WAL (Write-Ahead Log) diski %100 dolarsa, veritabanı "PANIC" vererek kendini kapatır. Başlatmaya çalışsanız da hata alırsınız.

### ❌ Asla Yapılmaması Gerekenler
- **ASLA** `pg_wal` (veya `pg_xlog`) dizinindeki dosyaları manuel olarak (rm ile) silmeyin! Veritabanı tutarlılığını kalıcı olarak bozarsınız.

### ✅ Acil Müdahale Adımları (Runbook)

**Adım 1: Diskte geçici yer açın (Logları veya gereksiz dosyaları silin)**
```bash
# Sadece log dosyalarını arşivleyin veya eski logları silin.
find /var/log/postgresql/ -type f -name "*.log" -mtime +7 -exec rm {} \;
```

**Adım 2: Gerekiyorsa PostgreSQL dışı dosya temizliği**
Eğer aynı sunucuda başka uygulamalar varsa, öncelikle onların temp dosyalarını temizleyin. Veritabanının açılması için 100MB bile yeterli olabilir.

**Adım 3: PostgreSQL'i başlatın ve `pg_wal` şişmesini engelleyin**
Eğer replikasyon nedeniyle WAL'lar biriktiyse, veritabanı açılır açılmaz Replication Slot'ları düşürün:
```sql
-- Hangi slot diski dolduruyor?
SELECT slot_name, plugin, slot_type, active, restart_lsn 
FROM pg_replication_slots;

-- Kullanılmayan / takılı kalmış slotu silin (WAL'ların serbest kalmasını sağlar)
SELECT pg_drop_replication_slot('takili_kalan_slot_adi');

-- Slot değilse: arşivleme mi başarısız? (failed_count artıyorsa archive_command'i düzeltin)
SELECT archived_count, failed_count, last_failed_wal, last_failed_time FROM pg_stat_archiver;
```

Tekrarını önlemek için `max_slot_wal_keep_size = 50GB` gibi bir sınır koyun ve disk %80'e geldiğinde alarm kurun.

---

## 2. Transaction ID Wraparound (XID Freeze) Krizi

PostgreSQL her işleme 32-bit'lik bir ID (XID) atar. XID sınırı (~2.1 milyar) dolmaya yaklaştığında sistem *"ERROR: database is not accepting commands that assign new XIDs to avoid wraparound data loss"* hatası vererek yeni XID atamayı durdurur: yazmalar reddedilir, okumalar çalışmaya devam eder.

### ✅ Acil Müdahale Adımları (Runbook)

**Adım 1: Dondurmayı engelleyenleri temizleyin (sunucuyu kapatmadan)**
Superuser olarak bağlanın. Aşağıdakiler durdukça `VACUUM` yaşı düşüremez:
```sql
SELECT gid, prepared FROM pg_prepared_xacts;                       -- ROLLBACK PREPARED 'gid';
SELECT pid, state, xact_start FROM pg_stat_activity
WHERE backend_xmin IS NOT NULL ORDER BY xact_start;                -- pg_terminate_backend(pid)
SELECT slot_name, active, xmin, catalog_xmin FROM pg_replication_slots; -- pg_drop_replication_slot('slot')
```

**Adım 2: En yaşlı tablolardan başlayarak `VACUUM`**
```sql
SELECT c.oid::regclass AS tablo, age(c.relfrozenxid) AS xid_yasi
FROM pg_class c WHERE c.relkind IN ('r', 'm', 't')
ORDER BY 2 DESC LIMIT 20;

VACUUM (VERBOSE) en_yasli_tablo;  -- FREEZE/FULL eklemeyin, amaç en az işle güvenli bölgeye dönmek
VACUUM;                           -- Ardından tüm veritabanı
```

**Adım 3: Tek kullanıcı modu (yalnızca PostgreSQL 13 ve öncesi, `VACUUM` normal modda reddediliyorsa)**
PostgreSQL 14+ sürümlerde gerekmez ve önerilmez; güvenlik kontrollerini devre dışı bırakır ve kesintiyi uzatır. Son parametre, bağlanılacak veritabanının adıdır:
```bash
systemctl stop postgresql-13
sudo -u postgres /usr/pgsql-13/bin/postgres --single -D /var/lib/pgsql/13/data mydb
# backend> VACUUM VERBOSE;     (çıkış: Ctrl+D)
systemctl start postgresql-13
```

---

## 3. Bağlantı Patlaması (Max_Connections Aşıldı)

Sistem *"FATAL: sorry, too many clients already"* hatası veriyor ve veritabanı kilitlendi, hiçbir uygulama bağlanamıyor. Siz de (DBA) `psql` ile bağlanamıyorsunuz.

### ✅ Acil Müdahale Adımları (Runbook)

**Adım 1: Acil (Reserved) Bağlantı Açma**
PostgreSQL `superuser_reserved_connections` parametresi ile (varsayılan: 3) sadece superuser'lara özel boş bağlantı ayırır. (PG 16+: superuser olmayan yöneticiler için `reserved_connections` ve `pg_use_reserved_connections` rolü de vardır.) Hemen `postgres` kullanıcısı ile doğrudan terminalden bağlanın:
```bash
psql -U postgres -d postgres
```

**Adım 2: Boşta Duran (Idle) Bağlantıları Kapatma (Terminate)**
Tüm slotları dolduran ama hiçbir şey yapmayan bağlantıları topluca vurun:
```sql
-- 5 dakikadan uzun süredir "idle" olan tüm bağlantıları kapat
SELECT pg_terminate_backend(pid)
FROM pg_stat_activity
WHERE state = 'idle'
  AND state_change < current_timestamp - INTERVAL '5 minutes'
  AND pid <> pg_backend_pid();
```

---

## 4. OOM (Out of Memory) Killer Veritabanını Kestiğinde

Linux işletim sistemi belleği tükettiğinde OOM-Killer devreye girer ve en çok RAM tüketen prosesi (genellikle PostgreSQL/postmaster) öldürür. Çekirdek logunda `Killed process 1234 (postgres)`, PostgreSQL logunda ise şu satırlar görülür:

```log
LOG:  server process (PID 1234) was terminated by signal 9: Killed
LOG:  terminating any other active server processes
```

Tek bir backend ölse bile PostgreSQL tüm bağlantıları kapatıp kendini kurtarma modunda yeniden başlatır.

### ✅ Acil Müdahale Adımları (Runbook)

**Adım 1: Kernel OOM Loglarını İnceleyin**
```bash
dmesg -T | grep -i 'killed process'
```

**Adım 2: Geçici Olarak Bellek Tüketimini (work_mem) Azaltın**
Eğer OOM sebebi spesifik bir analitik sorguysa, `work_mem` yüksek olabilir.
```sql
-- Sistem genelinde düşürün (yeniden başlatma gerekmez)
ALTER SYSTEM SET work_mem = '4MB';
SELECT pg_reload_conf();
```

**Adım 3: Swap ve Overcommit Ayarı (Önlem)**
PostgreSQL dokümanları `vm.overcommit_memory = 2` önerir (OOM killer'ı pasifize eder ve bellek bittiğinde fail verir, veritabanını öldürmez):
```bash
sysctl -w vm.overcommit_memory=2
```

Kalıcı olması için bu değeri ve belleğinize uygun `vm.overcommit_ratio` değerini `/etc/sysctl.d/` altındaki bir dosyaya yazın.

---

> **Özet:** Kriz anlarında en önemli kural **panik yapmamaktır**. Logları inceleyin, `pg_wal` ve konfigürasyon dosyalarına asla manuel müdahale etmeyin.
