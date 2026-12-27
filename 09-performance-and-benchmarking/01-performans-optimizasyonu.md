# Performans Optimizasyonu (Performance Tuning)

> **Bölüm Kapsamı:** Sorgu Planlayıcı Analizi (EXPLAIN), Autovacuum, Bellek ve I/O Ayarları, Paralel Sorgu

---

## 1. Sorgu Analizi (EXPLAIN)

MySQL'deki `EXPLAIN`'den çok daha detaylıdır. Sorgunun nasıl çalıştırılacağını (Execution Plan) gösterir.

### Anahtar Komutlar

- `EXPLAIN`: Sadece tahmini planı gösterir (Sorguyu çalıştırmaz).
- `EXPLAIN ANALYZE`: Sorguyu gerçekten çalıştırır ve gerçek süreyi gösterir.
- `EXPLAIN (ANALYZE, BUFFERS)`: **En önemlisi.** Sorgunun diskten (veya RAM'den) kaç sayfa (Page/Block) okuduğunu gösterir. PG 18+ sürümünde `ANALYZE` ile kendiliğinden gelir.

### Okuma Tipleri (Scan Types)

1. **Seq Scan (Sequential Scan):** Tablonun *tamamını* baştan sona okur. Küçük tablolarda hızlıdır, büyüklerde felakettir.
2. **Index Scan:** İndeksi kullanarak direkt satıra gider. Hızlıdır.
3. **Index Only Scan:** Veriyi almak için tablonun kendisine (Heap) çoğunlukla gitmeden, index dosyasından cevabı döner. Yakın zamanda değişmiş sayfalar için tabloya yine bakar (`Heap Fetches`).
4. **Bitmap Heap Scan:** Önce indexi tarayıp satırların yerlerini bir haritada (Bitmap) toplar, sonra tabloyu o haritaya göre okur. Çok sayıda satır dönecekse Index Scan'den daha verimlidir.

---

## 2. Autovacuum Tuning

PostgreSQL'in en yanlış anlaşılan sürecidir. **Asla kapatmayın!**
PostgreSQL MVCC (Multi-Version Concurrency Control) kullandığı için, silinen/güncellenen satırlar diskte "ölü" (dead tuple) olarak kalır. Autovacuum bunları temizler.

### Bloat (Şişkinlik) Sorunu

Autovacuum yetişemezse, tablo dosyasının boyutu sürekli büyür ama içindeki faydalı veri artmaz. Buna "Bloat" denir.

### Tuning Parametreleri (postgresql.conf)

Varsayılan ayarlar (özellikle büyük veritabanları için) çok yavaştır.

```ini
# Varsayılan: Autovacuum, tablonun %20'si değişince tetiklenir.
# Büyük tablo (100 Milyon satır) için bu 20 Milyon demektir -> Çok geç!
autovacuum_vacuum_scale_factor = 0.05  # %5'e düşürün (Daha sık, daha küçük temizlik)

# Varsayılan: Temizlik maliyeti limiti (200). Çok düşük.
# Modern SSD diskler için arttırın ki autovacuum sık sık uyuyup yavaşlamasın.
autovacuum_vacuum_cost_limit = 2000

# PG 18+: Eşiğe üst sınır. Çok büyük tabloda oran ne olursa olsun
# bu kadar satır değişince temizlik başlar (varsayılan 100 milyon).
autovacuum_vacuum_max_threshold = 100000000

# Varsayılan: Naptime (1dk). Birden fazla DB varsa azaltılabilir.
autovacuum_naptime = 1min
```

> [!TIP]
> Tablo bazında özel ayar yapabilirsiniz. Çok güncellenen `orders` tablosu için daha agresif bir vakum ayarı:
> `ALTER TABLE orders SET (autovacuum_vacuum_scale_factor = 0.01);`

---

## 3. Connection & Memory Tuning

### a. Bağlantı Limitleri (Connection Limits)

PostgreSQL process-based olduğu için her bağlantı pahalıdır.

- **`max_connections` (Default: 100):** Fiziksel sunucuda CPU çekirdek sayısı x 4'ü geçmemeye çalışın. 1000+ bağlantı gerekiyorsa **MUTLAKA PgBouncer** kullanın.
- **`superuser_reserved_connections` (Default: 3):** Acil durumlar için kenara ayrılan bağlantı sayısı. Bunu 5-10 yapın ki `max_connections` dolsa bile siz bağlanıp sorunu çözebilin.

### b. Checkpoint Tuning (I/O Dengeleme)

Varsayılan ayarlar, WAL dosyaları dolduğunda (max_wal_size) aniden tüm disk I/O'sunu tüketebilir (I/O Spike). Bunu zamana yaymak gerekir.

**Amaç:** Checkpoint işlemini o kadar yavaş yap ki, bir sonraki checkpoint zamanı gelene kadar disk I/O'su sürekli ama düşük seviyede olsun (Smooth I/O).

```ini
# Checkpoint daha seyrek olsun (default 5min)
checkpoint_timeout = 30min 

# İşlemi son ana bırakma, %90'lık zamana yay (PG 14+ default 0.9)
checkpoint_completion_target = 0.9

# Disk alanı varsa arttırın (Checkpoint sıklığını azaltır)
max_wal_size = 4GB 
min_wal_size = 1GB

# Checkpoint warning loglarına dikkat edin!
# "checkpoints are occurring too frequently" hatası alıyorsanız max_wal_size arttırın.
```

Checkpoint'lerin zamanla mı (`num_timed`), yoksa WAL dolduğu için mi (`num_requested`) çalıştığını izleyin. İkincisi yüksekse `max_wal_size` küçüktür:

```sql
SELECT num_timed, num_requested, buffers_written, write_time, sync_time
FROM pg_stat_checkpointer;   -- PG 17+. Öncesinde bu alanlar pg_stat_bgwriter içindeydi
```

### c. Sorgu Belleği: `hash_mem_multiplier`

Hash işlemleri (Hash Join, HashAggregate) `work_mem × hash_mem_multiplier` kadar bellek kullanabilir. Varsayılan çarpan PG 15'ten beri `2.0`'dır. Hash'ler diske taşıyor ama sıralamalar sorunsuzsa `work_mem` yerine bu çarpanı artırın.

### d. Asenkron I/O (PG 18+)

PostgreSQL 18, büyük okumalarda (Seq Scan, Bitmap Heap Scan, `VACUUM`) diski beklemeden sıradaki blokları istemeye başlar.

```ini
io_method = worker            # worker (varsayılan), io_uring (Linux) veya sync (eski davranış). Restart gerekir
io_workers = 3                # Yalnızca PG 18. Çok çekirdekli sunucuda artırın
# PG 19: io_workers kalktı; sayı bu aralıkta kendiliğinden ayarlanır
# io_min_workers = 2
# io_max_workers = 8
effective_io_concurrency = 16 # SSD/NVMe'de daha yüksek değer denenebilir
```

I/O'yu kimin yaptığını `pg_stat_io` gösterir (PG 16+):

```sql
SELECT backend_type, context, reads, writes, hits, evictions
FROM pg_stat_io
WHERE object = 'relation' AND (reads > 0 OR writes > 0)
ORDER BY reads + coalesce(writes, 0) DESC;
```

---

## 4. Query Optimizer Internals (Sorgu Planlayıcı)

PostgreSQL "Cost-Based Optimizer" (CBO) kullanır. Her potansiyel plan için bir maliyet hesaplar ve en ucuzunu seçer.

### a. Cost Parametreleri

Optimizer'ın kararlarını bu sabitler belirler:

```ini
# Disk I/O Maliyetleri
seq_page_cost = 1.0        # Sıralı okuma (HDD için referans)
random_page_cost = 4.0     # Rastgele okuma (HDD'de 4x daha pahalı)
# SSD Kullanıyorsanız: random_page_cost = 1.1 yapın!

# CPU Maliyetleri
cpu_tuple_cost = 0.01      # Bir satırı işleme
cpu_index_tuple_cost = 0.005 # Index satırını işleme
cpu_operator_cost = 0.0025 # + - * / gibi işlem maliyeti
```

### b. GEQO (Genetic Query Optimizer)

Çok fazla tabloyu join ediyorsanız (varsayılan: 12+), PostgreSQL tüm kombinasyonları denemek yerine Genetik Algoritma kullanır.

```ini
geqo = on
geqo_threshold = 12
```

### c. JIT (Just-In-Time Derleme)

JIT, uzun analitik sorgularda ifadeleri makine koduna derler. Kısa sorgularda derleme süresi kazançtan büyük olabilir; `EXPLAIN ANALYZE` çıktısındaki `JIT` bölümü bu süreyi gösterir. PG 12–18'de varsayılan **açık**, PG 19'da **kapalıdır**. Eski sürümlerde sorun yaratıyorsa kapatın: `ALTER DATABASE mydb SET jit = off;`

### d. Planı Manipüle Etmek (Hata Ayıklama)

Optimizer yanlış karar veriyorsa (örn: Index varken Seq Scan yapıyorsa), geçici olarak bazı yöntemleri kapatabilirsiniz:

```sql
SET enable_seqscan = off;  -- Seq scan yapmayı "çok pahalı" hale getirir
SET enable_nestloop = off; -- Nested loop join sevmez
-- Sorguyu çalıştır, planı gör, sonra tekrar aç!
```

---

## 5. Cache Warming (pg_prewarm)

Sunucu yeniden başladığında Shared Buffers (RAM) boştur ve ilk sorgular yavaştır. `pg_prewarm` ile tabloları RAM'e yükleyebilirsiniz.

```sql
CREATE EXTENSION pg_prewarm;

-- Tabloyu belleğe yükle
SELECT pg_prewarm('products');

-- Otomatik yükleme için postgresql.conf:
-- shared_preload_libraries = 'pg_prewarm'
-- pg_prewarm.autoprewarm = on
```

---

## 6. Parallel Query (Çok Çekirdekli Sorgu Gücü)

PostgreSQL 9.6 ile gelen bu özellik, tek bir sorguyu birden fazla CPU çekirdeğinde paralel çalıştırarak **3-10x hızlandırma** sağlayabilir.

### Nasıl Çalışır?

Büyük bir tablo taraması (Seq Scan) veya JOIN işlemi, birden fazla "worker" sürecine bölünür. Her worker, tablonun bir kısmını işler ve sonuçlar birleştirilir.

### Konfigürasyon (postgresql.conf)

```ini
# Sistem genelinde toplam paralel worker sayısı
max_parallel_workers = 8  # CPU çekirdek sayınızın %50-75'i
max_worker_processes = 8  # Üst sınır budur; yukarıdakini 8'den fazla yaparsanız bunu da artırın (restart)

# Tek bir sorgu için maksimum worker sayısı
max_parallel_workers_per_gather = 4  # 2-4 arası ideal

# Paralel işlem başlatma maliyeti (düşürürseniz daha sık kullanılır)
parallel_setup_cost = 1000  # Varsayılan: 1000
parallel_tuple_cost = 0.1   # Varsayılan: 0.1

# Paralel işlem için minimum tablo boyutu
min_parallel_table_scan_size = 8MB   # Varsayılan: 8MB
min_parallel_index_scan_size = 512kB # Varsayılan: 512kB
```

### EXPLAIN ile Kontrol

```sql
EXPLAIN (ANALYZE, BUFFERS) 
SELECT COUNT(*) FROM large_table WHERE status = 'active';

-- Çıktıda "Gather" ve "Parallel Seq Scan" görürseniz paralel çalıştı:
-- Gather (cost=... rows=... workers=4)
--   Workers Planned: 4
--   Workers Launched: 4
--   -> Parallel Seq Scan on large_table
```

### Limitasyonlar

Parallel query **her zaman** kullanılmaz. Şu durumlarda devre dışı kalır:

- Sorgu veri yazıyor veya satır kilitliyorsa (`INSERT/UPDATE/DELETE`, `FOR UPDATE/SHARE`)
- `CURSOR` veya PL/pgSQL `FOR ... IN SELECT` döngüsü kullanılıyorsa
- Sorguda `PARALLEL UNSAFE` işaretli bir fonksiyon varsa (kullanıcı fonksiyonlarında varsayılan budur)
- `SERIALIZABLE` isolation level kullanılıyorsa (yalnızca PG 11 ve öncesi; PG 12'de bu kısıt kalktı)
- Tablo çok küçükse (min_parallel_table_scan_size altında)

> [!TIP]
> OLTP (çok kısa sorgular) sistemlerde paralel query gereksizdir. Genel ayarı `max_parallel_workers_per_gather = 0` yapıp analitik oturumlarda `SET` ile açabilirsiniz. Tek bir tablo için kapatmak: `ALTER TABLE orders SET (parallel_workers = 0);`
