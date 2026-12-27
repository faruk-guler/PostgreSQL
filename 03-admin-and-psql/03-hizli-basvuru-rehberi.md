# Hızlı Başvuru Rehberi (Quick Reference & Cheat Sheet)

> **Bölüm Kapsamı:** Günlük DBA ve Geliştirici İşlemleri İçin psql Komutları ve Sık Kullanılan Teşhis Sorguları

---

## 1. psql Temel Komutlar

```bash
# Bağlantı
psql -U username -d database_name -h hostname -p 5432

# Şifresiz bağlantı için .pgpass dosyası
echo "localhost:5432:*:postgres:password" >> ~/.pgpass
chmod 600 ~/.pgpass
```

### Meta-Komutlar (Backslash)

| Komut | Açıklama |
| :------ | :--------- |
| `\l` | Veritabanlarını listele |
| `\c dbname` | Veritabanına bağlan |
| `\dt+` | Tabloları listele (boyut dahil) |
| `\di+` | İndeksleri listele |
| `\du` | Kullanıcıları listele |
| `\dn` | Şemaları listele |
| `\df` | Fonksiyonları listele |
| `\dv` | View'ları listele |
| `\d tablename` | Tablo yapısını göster |
| `\x auto` | Genişletilmiş görünüm (otomatik) |
| `\timing on` | Sorgu süresini göster |
| `\e` | Editörü aç (son sorguyu düzenle) |
| `\! command` | Shell komutu çalıştır |
| `\q` | Çıkış |

---

## 2. Sık Kullanılan Sorgular

### Veritabanı Boyutu

```sql
SELECT datname, pg_size_pretty(pg_database_size(datname)) 
FROM pg_database 
ORDER BY pg_database_size(datname) DESC;
```

### Tablo Boyutları (Top 10)

```sql
SELECT n.nspname AS schema, c.relname AS tablo,
       pg_size_pretty(pg_total_relation_size(c.oid)) AS size
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind IN ('r', 'm')
  AND n.nspname NOT IN ('pg_catalog', 'information_schema')
ORDER BY pg_total_relation_size(c.oid) DESC
LIMIT 10;
```

### Aktif Bağlantılar

```sql
SELECT datname, usename, client_addr, state, query
FROM pg_stat_activity
WHERE state != 'idle';
```

### Kilitlenen Sorgular

```sql
SELECT pid, pg_blocking_pids(pid) AS engelleyen_pidler,
       wait_event_type, now() - query_start AS sure, query
FROM pg_stat_activity
WHERE cardinality(pg_blocking_pids(pid)) > 0;
```

### Index Kullanım İstatistikleri

```sql
SELECT schemaname, relname, indexrelname, idx_scan, idx_tup_read, idx_tup_fetch
FROM pg_stat_user_indexes
ORDER BY idx_scan ASC;
-- idx_scan = 0: index taranmamış. Silmeden önce PRIMARY KEY/UNIQUE olmadığını, istatistiklerin
-- yeterince uzun süre toplandığını ve replikalarda da kullanılmadığını kontrol edin.
```

### Cache Hit Ratio (Hedef: >99%)

```sql
SELECT 
  sum(heap_blks_read) as heap_read,
  sum(heap_blks_hit)  as heap_hit,
  round(100.0 * sum(heap_blks_hit) / NULLIF(sum(heap_blks_hit) + sum(heap_blks_read), 0), 2) AS cache_hit_ratio
FROM pg_statio_user_tables;
```

---

## 3. Yedekleme ve Geri Yükleme

```bash
# Logical Backup (Custom Format)
pg_dump -U postgres -F c -f backup.dump dbname

# Geri Yükle (hedef veritabanı önceden oluşturulmalıdır)
createdb -U postgres -T template0 newdb
pg_restore -U postgres -d newdb backup.dump

# Physical Backup
pg_basebackup -h localhost -U replication_user -D /backup/base -F t -z -P

# Globals (Kullanıcılar, Roller)
pg_dumpall --globals-only > globals.sql
```

---

## 4. Performans ve Bakım

```sql
-- Vakum (Manuel)
VACUUM ANALYZE tablename;

-- Reindex (Concurrent - Yazmaları engellemeden)
REINDEX INDEX CONCURRENTLY idx_name;

-- Bloat Kontrolü (pg_stat_user_tables)
SELECT schemaname, relname, n_dead_tup, n_live_tup,
       round(n_dead_tup * 100.0 / NULLIF(n_live_tup + n_dead_tup, 0), 2) AS dead_ratio
FROM pg_stat_user_tables
WHERE n_dead_tup > 0
ORDER BY n_dead_tup DESC
LIMIT 10;
```

---

## 5. Güvenlik

```sql
-- Kullanıcı oluştur
CREATE ROLE appuser WITH LOGIN PASSWORD 'securepass';

-- Yetki ver
GRANT CONNECT ON DATABASE mydb TO appuser;
GRANT USAGE ON SCHEMA public TO appuser;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO appuser;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO appuser;

-- Gelecekteki tablolar için
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO appuser;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE ON SEQUENCES TO appuser;

-- Şifre değiştir (psql'de "\password appuser" daha güvenli: şifre loglara düz yazılmaz)
ALTER ROLE appuser WITH PASSWORD 'newpass';
```

---

## 6. Troubleshooting

### Servis Durumu

```bash
# RHEL/Rocky
systemctl status postgresql-16

# Log dosyası
tail -f /var/lib/pgsql/16/data/log/postgresql-*.log
```

### Bağlantı Sorunları

```bash
# pg_hba.conf kontrol
cat /var/lib/pgsql/16/data/pg_hba.conf

# Portu dinliyor mu?
ss -tulpn | grep 5432

# Firewall
firewall-cmd --list-all
```

### Yavaş Sorgu Tespiti (pg_stat_statements)

```sql
-- Önkoşul: shared_preload_libraries = 'pg_stat_statements' (restart), sonra:
-- CREATE EXTENSION pg_stat_statements;
SELECT calls, mean_exec_time, query
FROM pg_stat_statements
ORDER BY mean_exec_time DESC
LIMIT 10;
```
