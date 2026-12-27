# Sürüm Yükseltme ve Rutin Bakım

> **Bölüm Kapsamı:** pg_upgrade ile Hızlı Geçiş, Logical Replication ile Kısa Kesinti ve XID Wraparound Önleme

---

## 1. Upgrade Strategies (Sürüm Yükseltme)

PostgreSQL sürümleri "Major" (Ana) ve "Minor" (Ara) olarak ikiye ayrılır.

- **Minor (16.1 -> 16.2):** Sadece binary dosyaları değiştirip servisi yeniden başlatırsınız. Veri dosyaları değişmez. Kesinti süresi: Saniyeler.
- **Major (15 -> 16):** Veri dosyası formatı değişebilir. İşlem gerektirir.

### Yöntem A: pg_upgrade (Standart ve Link Modu)

Veriyi fiziksel olarak kopyalamadan, işletim sistemindeki hard-link mekanizmasını kullanarak sadece sistem tablolarını yükseltir (`--link` modu).

- **Avantaj:** Terabaytlarca veritabanını dakikalar (hatta saniyeler) içinde yükseltir.
- **Dezavantaj:** Veritabanını durdurmanız gerekir (Downtime).

#### 1. Yükseltme Öncesi Kontroller (Pre-Flight Checks)

Önce yeni sürümün paketlerini kurun ve **boş** bir küme oluşturun. Tüm komutlar `postgres` kullanıcısıyla çalıştırılır:

```bash
sudo dnf install postgresql16-server postgresql16-contrib
sudo -iu postgres
/usr/pgsql-16/bin/initdb -D /var/lib/pgsql/16/data
# Eski kümeyle aynı locale, encoding ve checksum ayarı gerekir (aşağıdaki kutuya bakın)
```

`postgresql.conf` ve `pg_hba.conf` ayarları **taşınmaz**; yeni kümede elle uygulayın.

Gerçek yükseltmeye geçmeden önce **`--check`** parametresi ile simülasyon yapılmalıdır. Bu komut hiçbir veriyi değiştirmez, sadece uyumluluğu doğrular:

```bash
# Simülasyon (Dry-Run):
/usr/pgsql-16/bin/pg_upgrade \
  -b /usr/pgsql-15/bin -B /usr/pgsql-16/bin \
  -d /var/lib/pgsql/15/data -D /var/lib/pgsql/16/data \
  --check
```

> [!IMPORTANT]
> **Pre-Flight Kritik Kontrol Noktaları:**
> 1. **Data Checksums:** Eski kümede checksum açıksa (`data_checksums = on`), yeni küme de `initdb -k` ile; kapalıysa checksum'sız başlatılmış olmalıdır. PG 18+ `initdb` checksum'ı varsayılan açar; eski küme checksum'sızsa `initdb --no-data-checksums` kullanın. Aksi halde pg_upgrade reddeder.
> 2. **Paylaşımlı Kütüphaneler (Shared Libraries):** Eski veritabanında `postgis`, `pg_stat_statements`, `timescaledb` gibi eklentiler varsa, bunların yeni PostgreSQL sürümü için derlenmiş paketleri (`dnf install postgis34_16`) yeni sunucuya önceden kurulmalıdır.
> 3. **Bağlantı Olmamalı:** Eski kümede hiçbir aktif işlem veya `prepared transaction` kalmamış olmalıdır.

#### 2. Yükseltmenin Yürütülmesi (`--link`)

> [!CAUTION]
> `--link` ile yükseltilen yeni küme **bir kez başlatıldıktan sonra eski kümeye dönülemez**: iki küme aynı dosyaları paylaşır. Geri dönüş planınız önceden alınmış, geri yüklemesi denenmiş bir yedek veya durdurulmuş bir standby olmalıdır. Yeterli disk varsa `--link` yerine `--clone` (XFS/btrfs reflink) daha güvenlidir.

```bash
# 1. Servisleri durdur (systemctl komutları root ile, pg_upgrade postgres ile)
systemctl stop postgresql-15 postgresql-16

# 2. Link modu ile yükselt (Dosyaları kopyalamaz, hard-link yapar)
/usr/pgsql-16/bin/pg_upgrade \
  -b /usr/pgsql-15/bin -B /usr/pgsql-16/bin \
  -d /var/lib/pgsql/15/data -D /var/lib/pgsql/16/data \
  --link

# 3. Yeni servisi başlat
systemctl start postgresql-16
```

#### 3. Yükseltme Sonrası Zorunlu Adımlar (Post-Upgrade)

PG 17 ve öncesine yükseltmede istatistikler taşınmaz; planlayıcı geçici olarak kötü planlar seçebilir. PG 18+ sürümüne yükseltmede kolon istatistikleri taşınır, `CREATE STATISTICS` ile oluşturulanlar taşınmaz.

```bash
# 1a. Hedef PG 17 veya öncesi: hızlıdan derine 3 aşamalı istatistik üretimi
/usr/pgsql-16/bin/vacuumdb --all --analyze-in-stages

# 1b. Hedef PG 18+: yalnızca eksik olanları üret, sonra normal ANALYZE
# vacuumdb --all --analyze-in-stages --missing-stats-only
# vacuumdb --all --analyze-only

# 2. Eklentileri güncelle (pg_upgrade gerekiyorsa bu dosyayı üretir)
psql -f update_extensions.sql postgres

# 3. Uygulama doğrulandıktan günler sonra: eski veri dosyalarını sil (geri dönüşü yoktur)
./delete_old_cluster.sh
```

Fiziksel standby'lar bu işlemle yükselmez; `rsync` yöntemiyle veya `pg_basebackup` ile yeniden kurulur.

#### 4. PG 19'a Geçerken Dikkat

- `md5` parolayla giriş uyarı üretir; önce SCRAM'a geçin.
- `max_locks_per_transaction` varsayılanı 128 oldu. Elle ayarladıysanız değeri ikiye katlayın.
- `io_workers` ayarı kalktı (`io_min_workers`, `io_max_workers`). Eski satır dosyada kalırsa sunucu açılmaz.
- JIT varsayılan olarak kapalıdır.
- `btree_gist` ile `inet`/`cidr` kolonlarında kurulu indeksleri ve gerekiyorsa tam metin / `pg_trgm` indekslerini yeniden kurun; `pg_upgrade --check` çıktısını ve sürüm notlarını okuyun.

### Yöntem B: Logical Replication (Kısa Kesinti)

Büyük ve kritik sistemlerde kesintiyi saniyelere indirir.

1. Yeni sunucuya PostgreSQL 16 kurun, şemayı aktarın: `pg_dumpall --globals-only` ve `pg_dump --schema-only`.
2. Eskide `CREATE PUBLICATION ... FOR ALL TABLES`, yenide `CREATE SUBSCRIPTION` çalıştırın (eskide `wal_level = logical` gerekir). Tablolarda `PRIMARY KEY` yoksa `UPDATE`/`DELETE` için `REPLICA IDENTITY` ayarlayın.
3. Geçiş anında eskide yazmayı durdurun, gecikmenin sıfırlandığını doğrulayın.
4. **Sequence değerlerini elle eşitleyin**; mantıksal replikasyon bunları taşımaz. (İki taraf da PG 19+ ise: `ALTER SUBSCRIPTION ... REFRESH SEQUENCES`.)
5. Uygulamayı yeni sunucuya yönlendirin, aboneliği silin.

> [!WARNING]
> `ALTER TABLE` gibi şema değişiklikleri ve büyük nesneler (large object) de taşınmaz. Geçiş bitene kadar şemayı dondurun.

**İlk kopyalama uzun sürüyorsa (PG 17+):** Mevcut bir fiziksel standby'ı `pg_createsubscriber` ile mantıksal aboneye çevirip ardından `pg_upgrade` ile yükseltebilirsiniz; veri baştan kopyalanmaz.

---

## 2. Maintenance Tasks (Rutin Bakım)

Otomatik vakum (`autovacuum`) her şeyi halletmez. DBA olarak yapmanız gerekenler:

### a. REINDEX (İndeksleri Yeniden Oluşturma)

Zamanla index dosyaları şişer ve verimsizleşir (Fragmentation).
PostgreSQL 12 ve üzeri, `REINDEX` işlemini **CONCURRENTLY** (Kilitlemeden) yapabilir.

```sql
-- Production sistemde çalışır, tabloyu kilitlemez.
REINDEX INDEX CONCURRENTLY idx_users_email;

-- Tüm şemayı onar
REINDEX SCHEMA CONCURRENTLY public;
```

### b. VACUUM FULL (Dikkat!)

Tablo çok fazla şişmişse (Bloat > %50), standart `VACUUM` diskte yer açmaz, sadece yerin tekrar kullanılmasını sağlar. Diskte yer açmak için `VACUUM FULL` gerekir.
**UYARI:** Bu komut tabloyu **Access Exclusive** kilidiyle kilitler! Çalıştığı süre boyunca tabloya okuma/yazma yapılamaz. Sadece bakım penceresinde çalıştırın veya `pg_repack` aracı kullanın.

PG 19+ sürümünde aynı işi `REPACK` yapar; `REPACK (CONCURRENTLY)` okuma ve yazmayı engellemez.

### c. pg_checksums (Veri Bozulması Kontrolü)

Diskte bit çürümesi (Bit rot) olup olmadığını kontrol eder.
Sunucu düzgün kapatılmışken çalıştırılır.

```bash
/usr/pgsql-16/bin/pg_checksums --check -D /var/lib/pgsql/16/data
```

Not: PostgreSQL 18'den itibaren `initdb` checksum'ları varsayılan olarak **açar**; 17 ve öncesinde varsayılan kapalıdır ve `--data-checksums` ile açılır. Sonradan açmak için (PG 12+) kümeyi düzgün şekilde kapatıp aşağıdaki komutu çalıştırmak yeterlidir; dump/restore gerekmez. Komut tüm blokları yerinde güncellediği için süresi veri boyutuna bağlıdır:

```bash
systemctl stop postgresql-16
sudo -u postgres /usr/pgsql-16/bin/pg_checksums --enable --progress -D /var/lib/pgsql/16/data
systemctl start postgresql-16
```

---

## 3. İzleme Kontrol Listesi (Daily Checklist)

Sabah kahvenizi içerken kontrol etmeniz gereken kritik sorgular:

### a. Replication Lag (Standby sunucular geride mi?)

```sql
-- Primary sunucuda çalıştırın
SELECT client_addr, state, sync_state, 
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) AS gecikme,
       replay_lag
FROM pg_stat_replication;
```

### b. Long Running Queries

```sql
-- 1 saatten uzun çalışan sorgular
SELECT pid, usename, state, now() - xact_start AS duration, query
FROM pg_stat_activity
WHERE state != 'idle' AND (now() - xact_start) > interval '1 hour';
```

### c. Transaction ID Wraparound (XID Wraparound)

**Bu, production'da karşılaşabileceğiniz en ağır kesinti nedenlerinden biridir.**

#### Sorun Nedir?

PostgreSQL her transaction'a 32-bit bir ID (XID) verir. Sayaç döner ve en fazla yaklaşık 2 milyar transaction geriye bakılabilir. Dondurulmamış satırlar bu sınırı aşarsa "gelecekte" sayılıp görünmez olurdu. PostgreSQL bunu önlemek için sınıra 3 milyon kala yeni XID vermeyi durdurur.

#### Belirtiler

```sql
-- 40 milyon kala uyarı, 3 milyon kala hata (metin sürüme göre değişir)
-- WARNING: database "mydb" must be vacuumed within 39985967 transactions
-- ERROR: database is not accepting commands that assign new XIDs to avoid wraparound data loss
```

Son durumda **yazmalar reddedilir, okumalar sürer.**

#### Neden Olur?

- `autovacuum` kapatılmış veya çok yavaş
- Çok uzun süren transaction'lar (`idle in transaction` state)
- Büyük tablolarda `VACUUM` hiç çalışmamış

#### Monitoring (İzleme)

```sql
-- Mevcut XID yaşı
SELECT datname, age(datfrozenxid) AS xid_age,
       pg_size_pretty(pg_database_size(datname)) AS db_size
FROM pg_database
WHERE datname NOT IN ('template0', 'template1')
ORDER BY age(datfrozenxid) DESC;

-- Yorumlama (autovacuum_freeze_max_age = 200M varsayılanıyla)
-- 200M civarı  : Normal. Bu yaşta zorunlu anti-wraparound autovacuum başlar
-- 400M+        : Autovacuum yetişemiyor; engelleyeni araştırın
-- 1 milyar+    : Acil. Aşağıdaki prosedürü uygulayın
-- ~2.1 milyar  : Yazmalar durur

-- Tablo bazında kontrol
SELECT c.oid::regclass AS tablo,
       age(c.relfrozenxid) AS xid_age,
       pg_size_pretty(pg_total_relation_size(c.oid)) AS boyut
FROM pg_class c
WHERE c.relkind IN ('r', 'm', 't')
  AND age(c.relfrozenxid) > 200000000
ORDER BY age(c.relfrozenxid) DESC
LIMIT 20;
```

#### Önleme (Prevention)

```ini
# postgresql.conf - Otomatik freeze ayarları
autovacuum = on  # ASLA KAPATMAYIN!
autovacuum_freeze_max_age = 200000000  # Varsayılan (200M)
autovacuum_multixact_freeze_max_age = 400000000

# Daha hızlı ve daha sık vacuum
# -1 "sınırsız" DEĞİLDİR: vacuum_cost_limit değerini (varsayılan 200) kullan demektir
autovacuum_vacuum_cost_limit = 2000
autovacuum_vacuum_scale_factor = 0.05  # Varsayılan: 0.2
```

```sql
-- Manuel freeze yalnızca gerektiğinde ve tablo bazında: artık değişmeyen büyük
-- arşiv tabloları veya toplu yükleme sonrası. Sakin saatte çalıştırın, yoğun I/O yapar.
VACUUM (FREEZE, VERBOSE) arsiv_2024;
```

Tüm veritabanına düzenli `VACUUM FREEZE` gerekmez; işi autovacuum yapar.

#### Acil Durum Prosedürü

Veritabanı yeni XID atamayı reddediyorsa (yazmalar hata verir, okumalar sürer) sunucuyu **kapatmayın**. PostgreSQL 14 ve sonrasında `VACUUM` bu durumda da normal modda çalışır; tek kullanıcı modu gereksizdir ve kesintiyi uzatır.

```sql
-- Superuser olarak, hata mesajında adı geçen veritabanına bağlanın.

-- 1. Dondurmayı engelleyenleri bulun. Bunlar temizlenmeden VACUUM işe yaramaz!
-- a) Unutulmuş prepared transaction'lar
SELECT gid, database, prepared, age(transaction) FROM pg_prepared_xacts ORDER BY 4 DESC;
-- Çözüm: COMMIT PREPARED 'gid';  veya  ROLLBACK PREPARED 'gid';

-- b) Uzun süren transaction'lar
SELECT pid, usename, state, xact_start, age(backend_xmin) AS xmin_yasi
FROM pg_stat_activity
WHERE backend_xmin IS NOT NULL OR backend_xid IS NOT NULL
ORDER BY xact_start;
-- Çözüm: SELECT pg_terminate_backend(pid);

-- c) Geride kalmış replication slot'ları
SELECT slot_name, active, age(xmin) AS xmin_yasi, age(catalog_xmin) AS katalog_yasi
FROM pg_replication_slots;
-- Çözüm (slot artık kullanılmıyorsa): SELECT pg_drop_replication_slot('slot_adi');

-- 2. En yaşlı tabloları yukarıdaki pg_class sorgusuyla bulup önce onları temizleyin.
-- Burada FREEZE veya FULL eklemeyin: amaç en az işle güvenli bölgeye dönmektir.
VACUUM (VERBOSE) en_yasli_tablo;

-- 3. Ardından tüm veritabanı
VACUUM;

-- 4. Yaşın düştüğünü doğrulayın
SELECT datname, age(datfrozenxid) FROM pg_database ORDER BY 2 DESC;
```

> [!NOTE]
> PostgreSQL 13 ve öncesinde `VACUUM` normal modda reddedilirse tek kullanıcı modu gerekir: servisi durdurun, `postgres` kullanıcısıyla `postgres --single -D <veri_dizini> <veritabanı>` komutunu çalıştırıp açılan satıra `VACUUM;` yazın, Ctrl+D ile çıkıp servisi başlatın.

> [!CAUTION]
> **En iyi önlem izlemektir.** Günlük kontrol listenizde XID yaşı olsun; 400 milyonu geçtiğinde uyarı, 1 milyarda acil alarm kurun.

### d. Disk Usage

```sql
-- Veritabanı boyutları
SELECT datname, pg_size_pretty(pg_database_size(datname)) 
FROM pg_database 
ORDER BY pg_database_size(datname) DESC;
```
