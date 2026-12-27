# PostgreSQL DBA Günlük Sağlık Taraması (Health Check Scriptleri)

> **Bölüm Kapsamı:** Bir Veritabanı Yöneticisi'nin (DBA) veya otomatik izleme sistemlerinin her sabah veya belirli aralıklarla çalıştırıp veritabanının genel durumunu (röntgenini) çekeceği standartlaştırılmış SQL Toolkit'i.

---

## 1. Veritabanı Cache Hit Ratio (Önbellek Başarısı)

Performansın en büyük belirleyicisi diske gitmeden bellekten (RAM) okunan veri oranıdır. İdeal değer **%99 ve üzeri** olmalıdır.

```sql
SELECT 
  sum(heap_blks_read) as heap_read,
  sum(heap_blks_hit)  as heap_hit,
  ROUND(sum(heap_blks_hit) / (sum(heap_blks_hit) + sum(heap_blks_read) + 0.0001) * 100, 2) as ratio
FROM 
  pg_statio_user_tables;
```
*Not: Eğer bu oran %95'in altındaysa, sunucuda yeterli `shared_buffers` veya RAM (OS cache) yok demektir.*

---

## 2. Kullanılmayan (Dead) İndeksler

İndeksler okumayı hızlandırır ancak yazmayı yavaşlatır. Hiç kullanılmayan indeksler sistemi yorar.

```sql
SELECT
    schemaname,
    relname AS table_name,
    indexrelname AS index_name,
    pg_size_pretty(pg_relation_size(i.indexrelid)) AS index_size,
    idx_scan AS number_of_scans
FROM
    pg_stat_user_indexes i
JOIN 
    pg_index idx ON idx.indexrelid = i.indexrelid
WHERE
    idx_scan = 0
    AND idx.indisunique IS FALSE
ORDER BY
    pg_relation_size(i.indexrelid) DESC;
```
*Çözüm: Bu listede yüksek boyutlu ve 0 scan (hiç okunmamış) indeksler varsa `DROP INDEX CONCURRENTLY` ile silinmelidir.*

---

## 3. Tablo Şişkinliği (Table Bloat) Kestirimi

PostgreSQL'de silinen/güncellenen satırlar anında diskten silinmez (Dead Tuples). Vacuum zamanında temizleyemezse tablo şişer (Bloat).

```sql
-- Gerçek bloat oranı için pgstattuple extension'ı önerilir ancak 
-- istatistiksel bloat tespiti için ölü satır sayısına bakılabilir:
SELECT 
  relname AS "Table Name", 
  n_live_tup AS "Live Tuples", 
  n_dead_tup AS "Dead Tuples", 
  ROUND((n_dead_tup::numeric / (n_live_tup + n_dead_tup + 0.0001)) * 100, 2) AS "Bloat %",
  last_autovacuum AS "Last AutoVacuum"
FROM 
  pg_stat_user_tables 
WHERE 
  n_dead_tup > 10000 
ORDER BY 
  "Bloat %" DESC;
```
*Çözüm: Bloat oranı %20'leri aşıyorsa `VACUUM ANALYZE` yapılmalı veya autovacuum ayarları agresifleştirilmelidir.*

---

## 4. İndekslenmemiş Foreign Key (Yabancı Anahtar) Tespiti

Eğer bir Foreign Key sütununda indeks yoksa, ana tablodan silinen **her satır** için referans tablo baştan sona taranır. Toplu silmeler çok uzar; bu sırada tutulan satır kilitleri de diğer işlemleri bekletir.

```sql
-- İndeks eksik olan FK'leri bulma
SELECT
    c.conrelid::regclass AS table_name,
    c.conname AS foreign_key_name,
    (SELECT string_agg(a.attname, ', ' ORDER BY k.sira)
     FROM unnest(c.conkey) WITH ORDINALITY AS k(attnum, sira)
     JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum) AS columns
FROM
    pg_constraint c
WHERE
    c.contype = 'f'
    AND NOT EXISTS (
        -- FK kolonları indeksin BAŞINDA olmalı; ortada olması yetmez
        SELECT 1
        FROM pg_index i
        WHERE i.indrelid = c.conrelid
          AND i.indisvalid
          AND i.indpred IS NULL
          AND (i.indkey::int2[])[0:cardinality(c.conkey) - 1] @> c.conkey
    );
```
*Çözüm: Bu listede dönen tüm sütunlara uygun indeks (B-Tree) tanımlayın.*

---

## 5. Sequence Tüketim Riski (Max Value Sınırı)

`serial` veya `integer` tipindeki primary key'ler 2.1 milyar sınırına dayanabilir. Sınır dolarsa yeni veri eklenemez (Yıkıcı kesinti).

```sql
-- Sınır, sequence'in kendi üst sınırı ile bağlı olduğu kolonun tipinden küçük olanıdır.
-- (integer kolonu bigint bir sequence besliyorsa kolon önce dolar)
WITH seq AS (
    SELECT
        q.seqrelid::regclass AS sequence_name,
        d.refobjid::regclass AS table_name,
        a.attname AS column_name,
        pg_sequence_last_value(q.seqrelid) AS current_value,
        LEAST(q.seqmax, CASE a.atttypid
                            WHEN 'int2'::regtype THEN 32767
                            WHEN 'int4'::regtype THEN 2147483647
                        END) AS max_value
    FROM pg_sequence q
    LEFT JOIN pg_depend d
           ON d.classid = 'pg_class'::regclass AND d.objid = q.seqrelid
          AND d.refclassid = 'pg_class'::regclass AND d.refobjsubid > 0
          AND d.deptype IN ('a', 'i')
    LEFT JOIN pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid
)
SELECT *, ROUND(100.0 * current_value / max_value, 2) AS percent_used
FROM seq
WHERE current_value IS NOT NULL
ORDER BY percent_used DESC;
```
*Çözüm: Yüzde 80 üzerine çıkan ID alanları mutlaka `BIGINT`'e taşınmalıdır.*

---

## 6. Uzun Süren ve Kilitlenen İşlemler (Long Running TX)

30 dakikadan uzun süredir çalışan ve sistemi meşgul eden sorgular:

```sql
SELECT 
    pid, 
    usename, 
    datname, 
    state, 
    current_timestamp - xact_start AS duration, 
    query 
FROM 
    pg_stat_activity 
WHERE 
    state != 'idle' 
    AND xact_start < current_timestamp - INTERVAL '30 minutes'
ORDER BY 
    duration DESC;
```
