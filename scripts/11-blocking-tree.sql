-- ============================================================================
-- Betik: 11-blocking-tree.sql
-- Amaç: Kilit Ağacı (Lock Tree) - Hangi Oturum Kimi Kilitliyor?
-- ============================================================================

\echo '=== 1. KİLİTLENEN VE KİLİTLEYEN OTURUMLARIN AYRINTILI LİSTESİ ==='

SELECT 
    bekleyen.pid        AS kilitlenen_pid,
    bekleyen.usename    AS kilitlenen_kullanici,
    engelleyen.pid      AS kilitleyen_pid,
    engelleyen.usename  AS kilitleyen_kullanici,
    engelleyen.state    AS kilitleyen_durumu, -- 'idle in transaction' ise açık unutulmuş transaction
    bekleyen.query      AS kilitlenen_sorgu,
    engelleyen.query    AS kilitleyen_son_sorgu,
    NOW() - bekleyen.state_change AS bekleme_suresi
FROM pg_stat_activity bekleyen
CROSS JOIN LATERAL unnest(pg_blocking_pids(bekleyen.pid)) AS b(pid)
JOIN pg_stat_activity engelleyen ON engelleyen.pid = b.pid
ORDER BY bekleme_suresi DESC;
\echo ''
\echo '=== 2. pg_blocking_pids İLE TEK SATIRDA KİLİT ENGELİ ÖZETİ ==='

SELECT 
    pid AS kilitlenen_pid,
    pg_blocking_pids(pid) AS engelleyen_pid_listesi,
    NOW() - state_change AS bekleme_suresi,
    wait_event_type,
    wait_event,
    SUBSTRING(query, 1, 120) AS bekleyen_sorgu
FROM pg_stat_activity
WHERE cardinality(pg_blocking_pids(pid)) > 0;

