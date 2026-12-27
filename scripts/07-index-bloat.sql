-- ============================================================================
-- Betik: 07-index-bloat.sql
-- Amaç: B-Tree İndekslerindeki Şişkinlik (Bloat) ve Boşa Harcanan Disk Boyutunu Tespit Etme
-- ============================================================================

-- NOT: Bu bir TAHMİNDİR; ANALYZE istatistiklerindeki ortalama kolon genişliğine dayanır.
-- Tekrarlı değerlerde (PG 13+ deduplication) gerçek bloat burada görünenden fazla olabilir.
-- Kesin ölçüm (indeksi baştan sona okur):
--   CREATE EXTENSION pgstattuple;
--   SELECT avg_leaf_density, leaf_fragmentation FROM pgstatindex('sema_adi.indeks_adi');

\echo '=== B-TREE İNDEKS BLOAT VE BOŞA GİDEN ALAN TAHMİNİ (İLK 20) ==='

WITH btree_index_atts AS (
    -- İndeksteki her kolonun ortalama genişliğini istatistiklerden al
    SELECT
        n.nspname,
        ic.oid AS indexrelid,
        ic.relname,
        ic.reltuples::numeric AS reltuples,
        ic.relpages,
        current_setting('block_size')::numeric AS bs,
        COALESCE(substring(array_to_string(ic.reloptions, ' ') FROM 'fillfactor=([0-9]+)')::numeric, 90) AS ff,
        SUM(COALESCE((1 - s.null_frac) * s.avg_width, 0))::numeric AS veri_genisligi,
        BOOL_OR(COALESCE(s.null_frac, 0) > 0) AS null_var,
        BOOL_OR(s.attname IS NULL) AS istatistik_eksik
    FROM pg_index i
    JOIN pg_class ic ON ic.oid = i.indexrelid
    JOIN pg_class tc ON tc.oid = i.indrelid
    JOIN pg_namespace n ON n.oid = ic.relnamespace
    JOIN pg_am am ON am.oid = ic.relam
    JOIN pg_attribute ia ON ia.attrelid = ic.oid AND ia.attnum > 0
    -- Normal kolonların istatistiği tablo adıyla, ifade kolonlarınınki indeks adıyla saklanır
    LEFT JOIN pg_attribute ta ON ta.attrelid = tc.oid AND ta.attnum = i.indkey[ia.attnum - 1] AND ta.attnum > 0
    LEFT JOIN pg_stats s ON s.schemaname = n.nspname
        AND s.tablename = CASE WHEN ta.attnum IS NULL THEN ic.relname ELSE tc.relname END
        AND s.attname = COALESCE(ta.attname, ia.attname)
        AND NOT s.inherited
    WHERE am.amname = 'btree'
      AND n.nspname NOT IN ('pg_catalog', 'information_schema')
      AND ic.relkind = 'i'
      AND ic.relpages > 10 -- Çok küçük indeksleri hariç tut
      AND ic.reltuples > 0
    GROUP BY 1, 2, 3, 4, 5, 6, 7
),
index_bloat_calc AS (
    SELECT
        nspname AS sema_adi,
        relname AS indeks_adi,
        bs,
        bs * relpages AS toplam_indeks_boyutu_byte,
        -- Kayıt = 4 bayt satır göstericisi + 8 bayt başlık (NULL varsa +8) + veri; 8 bayta yuvarlanır
        -- Sayfa = blok - 24 bayt başlık - 16 bayt B-Tree özel alanı, fillfactor kadar dolu (+1 meta sayfa)
        1 + CEIL(
            reltuples * (4 + 8 * CEIL((8 + CASE WHEN null_var THEN 8 ELSE 0 END + veri_genisligi) / 8))
            / ((bs - 24 - 16) * ff / 100)
        ) AS tahmini_sayfa
    FROM btree_index_atts
    WHERE NOT istatistik_eksik -- ANALYZE yapılmamış tabloları atla
)
SELECT 
    sema_adi,
    indeks_adi,
    pg_size_pretty(toplam_indeks_boyutu_byte::bigint) AS mevcut_boyut,
    pg_size_pretty(GREATEST(toplam_indeks_boyutu_byte - (tahmini_sayfa * bs), 0)::bigint) AS bosa_harcanan_boyut,
    ROUND(
        (GREATEST(toplam_indeks_boyutu_byte - (tahmini_sayfa * bs), 0)::numeric / NULLIF(toplam_indeks_boyutu_byte, 0)) * 100, 
        1
    ) AS bloat_yuzdesi
FROM index_bloat_calc
WHERE toplam_indeks_boyutu_byte > 5 * 1024 * 1024 -- En az 5 MB
ORDER BY GREATEST(toplam_indeks_boyutu_byte - (tahmini_sayfa * bs), 0) DESC
LIMIT 20;

-- ============================================================================
-- DBA NOTU & ÇÖZÜM:
-- Bloat oranı %40'ın üzerinde olan ve yüzlerce megabayt boşa yer tutan indeksler için
-- canlı sistemi kilitlemeden yeniden inşa yöntemi uygulanmalıdır:
--
-- REINDEX INDEX CONCURRENTLY sema_adi.indeks_adi;
-- 
-- Not: CONCURRENTLY yazmaları engellemez; yarıda kalırsa geriye INVALID bir indeks bırakabilir, onu silin.
-- ============================================================================

