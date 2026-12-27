-- ============================================================================
-- Betik: 09-unused-indexes.sql
-- Amaç: Hiç Kullanılmayan (Sıfır Taranan) ve Mükerrer İndeksleri Tespit Etme
-- Tehlike: Her gereksiz indeks INSERT/UPDATE/DELETE işlemlerini dramatik yavaşlatır!
-- ============================================================================

\echo '=== 1. HİÇ KULLANILMAYAN İNDEKS LİSTESİ (Sıfır Tarananlar, PK ve Unique Hariç) ==='
SELECT 
    schemaname AS sema,
    relname AS tablo_adi,
    indexrelname AS indeks_adi,
    pg_size_pretty(pg_relation_size(i.indexrelid)) AS indeks_boyutu,
    idx_scan AS taranma_sayisi,
    idx_tup_read AS okunan_satir_sayisi,
    idx_tup_fetch AS alinan_satir_sayisi
FROM pg_stat_user_indexes ui
JOIN pg_index i ON ui.indexrelid = i.indexrelid
WHERE 0 = idx_scan
  AND NOT indisprimary -- Primary Key'leri koru
  AND NOT indisunique   -- Unique kısıtları koru
  AND NOT indisexclusion -- EXCLUDE kısıtlarını koru
  AND pg_relation_size(i.indexrelid) > 1024 * 1024 -- 1MB üzeri
ORDER BY pg_relation_size(i.indexrelid) DESC;

\echo ''
\echo '=== 2. MÜKERRER VEYA ÖN EK (PREFIX) ÇAKIŞAN İNDEKS ANALİZİ ==='
-- Örnek: (a, b) indeksi varken ayrıca sadece (a) indeksi açılmışsa, (a) indeksi gereksizdir!
-- Yalnızca aynı türde, aynı operatör sınıfı/collation/sıralamaya sahip, ifadesiz ve
-- aynı koşullu (partial) indeksler karşılaştırılır. UNIQUE olanlar gereksiz sayılmaz.
WITH idx AS (
    SELECT i.indexrelid, i.indrelid, i.indisunique, i.indnatts, i.indnkeyatts,
           c.relam,
           (string_to_array(i.indkey::text, ' '))      AS kolonlar,
           (string_to_array(i.indclass::text, ' '))    AS opsiniflari,
           (string_to_array(i.indcollation::text, ' ')) AS collationlar,
           (string_to_array(i.indoption::text, ' '))   AS secenekler,
           COALESCE(pg_get_expr(i.indpred, i.indrelid), '') AS kosul
    FROM pg_index i
    JOIN pg_class c ON c.oid = i.indexrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE i.indisvalid
      AND i.indexprs IS NULL
      AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'pg_toast')
)
SELECT
    a.indrelid::regclass   AS tablo_adi,
    a.indexrelid::regclass AS gereksiz_olabilir,
    b.indexrelid::regclass AS kapsayan_indeks,
    pg_size_pretty(pg_relation_size(a.indexrelid)) AS kazanilacak_alan
FROM idx a
JOIN idx b
  ON b.indrelid = a.indrelid
 AND b.indexrelid <> a.indexrelid
 AND b.relam = a.relam
 AND b.kosul = a.kosul
 AND b.indnkeyatts >= a.indnkeyatts
 AND b.kolonlar[1:a.indnkeyatts]     = a.kolonlar[1:a.indnkeyatts]
 AND b.opsiniflari[1:a.indnkeyatts]  = a.opsiniflari[1:a.indnkeyatts]
 AND b.collationlar[1:a.indnkeyatts] = a.collationlar[1:a.indnkeyatts]
 AND b.secenekler[1:a.indnkeyatts]   = a.secenekler[1:a.indnkeyatts]
-- Ön ek kuralı yalnızca B-Tree için geçerlidir; diğer türlerde birebir aynı olmalı
WHERE (a.relam = (SELECT oid FROM pg_am WHERE amname = 'btree') OR b.indnkeyatts = a.indnkeyatts)
  AND a.indnatts = a.indnkeyatts            -- INCLUDE kolonu olan indeksi gereksiz sayma
  AND NOT a.indisunique
  -- Birebir aynı iki indeksten yalnızca birini listele
  AND (b.indnatts > a.indnatts OR b.indisunique OR b.indexrelid < a.indexrelid)
ORDER BY pg_relation_size(a.indexrelid) DESC;
-- ============================================================================
-- DBA NOTU & EYLEM:
-- Standby sunucular kendi sayaçlarını tutar: indeks yalnızca replikada kullanılıyor olabilir,
-- silmeden önce betiği her standby'da da çalıştırın.
-- Sıfır taranan indeksleri kaldırmadan önce veritabanının istatistik toplama
-- süresinin (pg_stat_database.stats_reset) yeterince uzun olduğundan 
-- (en az birkaç hafta/ay, aylık raporlama döngülerini görecek kadar) emin olun.
-- 
-- Güvenli silme komutu:
-- DROP INDEX CONCURRENTLY IF EXISTS sema.indeks_adi;
-- ============================================================================

