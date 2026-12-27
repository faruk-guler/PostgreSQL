-- ============================================================================
-- Betik: 04-xid-wraparound-risk.sql
-- Amaç: Transaction ID (XID) Tüketimi ve Wraparound Felaket Riski Denetimi
-- Hedef: 2 Milyar limitine yaklaşan tabloları tespit edip acil müdahale sağlamak
-- ============================================================================

\echo '=== 1. VERİTABANI BAZINDA XID WRAPAROUND YAKLAŞMA YÜZDESİ ==='
-- 2 Milyar limite kalan mesafe kritik seviyeye (%100'e) gelirse PostgreSQL
-- veri kaybını önlemek için yeni XID vermeyi durdurur: yazmalar reddedilir, okumalar sürer.
SELECT 
    datname AS veritabani,
    age(datfrozenxid) AS en_eski_xid_yasi,
    2000000000 - age(datfrozenxid) AS wraparounda_kalan_xid_sayisi,
    ROUND((age(datfrozenxid)::numeric / 2000000000) * 100, 2) AS wraparound_riski_yuzde,
    CASE 
        WHEN (age(datfrozenxid)::numeric / 2000000000) > 0.80 THEN 'ACİL KRİTİK: ENGELLEYENİ BULUN VE HEMEN VACUUM YAPIN!'
        WHEN (age(datfrozenxid)::numeric / 2000000000) > 0.50 THEN 'UYARI: Freeze yaşı yüksek'
        ELSE 'SAĞLIKLI'
    END AS durum
FROM pg_database
WHERE datallowconn
ORDER BY age(datfrozenxid) DESC;

\echo ''
\echo '=== 2. TABLO DÜZEYİNDE EN YAŞLI İLK 15 TABLO (EN ÇOK DONDURULMAYI BEKLEYENLER) ==='
SELECT 
    c.oid::regclass AS tablo_adi,
    age(c.relfrozenxid) AS tablo_xid_yasi,
    pg_size_pretty(pg_total_relation_size(c.oid)) AS tablo_toplam_boyutu,
    ROUND((age(c.relfrozenxid)::numeric / 2000000000) * 100, 2) AS tehlike_yuzdesi,
    current_setting('autovacuum_freeze_max_age')::bigint - age(c.relfrozenxid) AS agresif_autovacuum_baslama_kalan_xid
FROM pg_class c
WHERE c.relkind IN ('r', 't', 'm') -- Tablolar, TOAST ve Materialized View'lar (sistem katalogları dahil)
ORDER BY age(c.relfrozenxid) DESC
LIMIT 15;

\echo ''
\echo '=== 3. MULTIXACT YAŞI KONTROLÜ (pg_multixact) ==='
SELECT 
    c.oid::regclass AS tablo_adi,
    mxid_age(c.relminmxid) AS multixact_yasi,
    ROUND((mxid_age(c.relminmxid)::numeric / 2000000000) * 100, 2) AS multixact_tehlike_yuzdesi
FROM pg_class c
WHERE c.relkind IN ('r', 't', 'm')
ORDER BY mxid_age(c.relminmxid) DESC
LIMIT 10;

-- ============================================================================
-- DBA NOTU & EYLEM PLANI:
-- 200 milyon civarı yaş normaldir (autovacuum bu yaşta dondurmaya başlar).
-- 400 milyonu aşan tablolarda autovacuum yetişemiyor demektir. Sırayla:
-- 1. Engelleyenleri temizleyin: uzun transaction'lar, pg_prepared_xacts, eski replication slot'lar.
-- 2. En yaşlı tabloyu temizleyin. FREEZE eklemeyin; amaç en az işle yaşı düşürmektir:
--    VACUUM (VERBOSE) public.cok_eski_tablo;
-- ============================================================================
