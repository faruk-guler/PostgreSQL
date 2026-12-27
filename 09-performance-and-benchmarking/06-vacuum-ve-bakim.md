# Vacuum ve Veritabanı Bakımı

PostgreSQL'de `UPDATE` ve `DELETE` satırları diskten hemen silmez. `DELETE` satırı silinmiş olarak işaretler; `UPDATE` ise eski satırı bırakıp yeni bir kopya yazar. Geride kalan eski sürümlere **ölü satır (dead tuple)** denir.

Bunun nedeni **MVCC** (Multiversion Concurrency Control) mimarisidir: siz bir satırı güncellerken, daha önce başlamış bir sorgu o satırın eski halini okumaya devam edebilir. Bu sayede okuyan yazanı, yazan okuyanı beklemez. Bedeli, eski sürümlerin sonradan temizlenmesidir. Bu işi `VACUUM` yapar.

---

## 1. Dead Tuple ve "Table Bloat" (Tablo Şişmesi)

Ölü satırlar temizlenmezse yeni veriler dosyanın sonuna eklenir ve tablo büyür. İçinde 5 milyon satır olan bir tablo, diskte 50 milyon satırlık yer kaplayabilir. Buna **bloat (şişme)** denir.

Şişen tablolar:
1.  Diski gereksiz yere doldurur.
2.  Seq Scan'i yavaşlatır, çünkü boş ve ölü alanlar da okunur.
3.  Bellek verimini düşürür: `shared_buffers` işe yaramayan sayfalarla dolar.
4.  İndeksleri de şişirir. İndeksler ölü satırların adreslerini de taşır.

### Kendiniz Deneyin

Aşağıdaki deneme şişmenin nasıl oluştuğunu ve neyin düzelttiğini gösterir. Test veritabanında çalıştırın. Boyutlar yaklaşıktır:

```sql
-- Autovacuum araya girmesin diye yalnızca bu tabloda kapatılıyor
CREATE TABLE sisme_deneme (id int, veri text) WITH (autovacuum_enabled = false);
INSERT INTO sisme_deneme SELECT g, md5(g::text) FROM generate_series(1, 1000000) g;
SELECT pg_size_pretty(pg_relation_size('sisme_deneme'));   -- ~65 MB

UPDATE sisme_deneme SET veri = md5(veri);                  -- Her satırın yeni kopyası yazılır
SELECT pg_size_pretty(pg_relation_size('sisme_deneme'));   -- ~130 MB (yarısı ölü)

VACUUM sisme_deneme;                                       -- Ölü alan "boş" işaretlenir
SELECT pg_size_pretty(pg_relation_size('sisme_deneme'));   -- ~130 MB (dosya küçülmedi)

UPDATE sisme_deneme SET veri = md5(veri);                  -- Boşalan alan yeniden kullanılır
SELECT pg_size_pretty(pg_relation_size('sisme_deneme'));   -- ~130 MB (büyümedi)

VACUUM FULL sisme_deneme;                                  -- Tablo baştan yazılır
SELECT pg_size_pretty(pg_relation_size('sisme_deneme'));   -- ~65 MB

DROP TABLE sisme_deneme;
```

Asıl ders ortadaki iki adımdadır: normal `VACUUM` dosyayı küçültmez ama **büyümesini durdurur**. Düzenli temizlenen bir tabloda bir miktar boş alan olması normaldir ve istenen durumdur.

---

## 2. VACUUM Nedir?

`VACUUM` ölü satırları bulur, yerlerini yeniden kullanılabilir yapar. Bu sırada dört iş görür:

1.  **Yer açar:** Ölü satırları ve indekslerdeki karşılıklarını temizler, boş alanı Free Space Map'e yazar.
2.  **Index Only Scan'i hızlandırır:** Tüm satırları herkese görünür olan sayfaları Visibility Map'te işaretler.
3.  **Eski satırları dondurur (freeze):** İşlem numaralarının (XID) tükenmesini önler. Bu iş yapılmazsa sunucu sonunda yazmaları reddeder.
4.  **İstenirse istatistikleri günceller:** `VACUUM ANALYZE` olarak çalıştırılırsa.

### Normal VACUUM
*   Okuma ve yazmayı **engellemez**. Yalnızca `ALTER TABLE` gibi şema değişiklikleriyle ve aynı tablodaki başka bir `VACUUM` ile çakışır.
*   **Dosya boyutunu genellikle küçültmez.** Yalnızca dosyanın **sonundaki** boş sayfaları işletim sistemine geri verebilir.

```sql
VACUUM urunler;
VACUUM (VERBOSE, ANALYZE) urunler;   -- Ne yaptığını ayrıntılı yazar, istatistikleri de günceller
```

### VACUUM FULL
*   Tabloyu ve indekslerini yeni dosyalara baştan yazar. Boş alanı işletim sistemine geri verir.
*   **Tabloyu tamamen kilitler (Access Exclusive Lock).** İşlem bitene kadar `SELECT` bile çalışmaz.
*   İşlem sırasında tablonun yeni kopyası kadar **ek disk alanı** ister. Dolmuş bir diski kurtarmak için kullanılamayabilir.
*   PG 19'da yerini `REPACK` komutu aldı. `REPACK (CONCURRENTLY)` tabloyu kilitli tutmadan aynı işi yapar.

```sql
VACUUM FULL urunler;
```

### Hangisini Ne Zaman Kullanmalı?

| Durum | Yapılacak |
|---|---|
| Günlük işleyiş | Hiçbir şey; autovacuum halleder |
| Büyük bir `DELETE` veya `UPDATE` sonrası | `VACUUM (ANALYZE) tablo;` |
| Toplu veri yükleme sonrası | `VACUUM (ANALYZE) tablo;` (Index Only Scan de hemen verimli olur) |
| Tablonun çoğu silindi, disk alanı geri lazım | Kilitsiz araç (`pg_repack` veya PG 19 `REPACK (CONCURRENTLY)`); kesinti mümkünse `VACUUM FULL` |
| Tablodaki **tüm** satırlar silinecek | `DELETE` yerine `TRUNCATE`: anında biter, ölü satır bırakmaz |
| Eski aylar düzenli siliniyor | Tabloyu tarihe göre bölümleyin; `DELETE` yerine eski bölümü `DROP` edin |

---

## 3. Autovacuum Daemon (Otomatik Temizlikçi)

`autovacuum` arka planda çalışır, tabloların ne kadar değiştiğini izler ve eşiği aşanlara `VACUUM` ve `ANALYZE` uygular. **Kapatılmamalıdır.** Yetişemiyorsa çözüm elle temizlik değil, ayarlarını güçlendirmektir.

### Ne Zaman Devreye Girer?

```text
VACUUM  eşiği = 50 + 0.2 × satır sayısı     (ölü satır sayısı bunu geçince)
ANALYZE eşiği = 50 + 0.1 × satır sayısı     (değişen satır sayısı bunu geçince)
```

Sayılar `autovacuum_vacuum_threshold`, `autovacuum_vacuum_scale_factor` ve bunların `analyze` karşılıklarının varsayılanlarıdır. Oran sabit olduğu için tablo büyüdükçe temizlik seyrekleşir:

| Satır sayısı | Temizlik için gereken ölü satır (varsayılan) | Oran 0.01 yapılırsa |
|---:|---:|---:|
| 10 bin | 2.050 | 150 |
| 1 milyon | 200 bin | 10 bin |
| 100 milyon | 20 milyon | 1 milyon |
| 1 milyar | 200 milyon (PG 18+: en fazla 100 milyon) | 10 milyon |

Küçük tablolarda varsayılan değer uygundur. Sorun, çok güncellenen büyük tablolarda çıkar. Bu yüzden oranı tüm sunucuda değil, **o tabloda** düşürün:

```sql
ALTER TABLE siparisler SET (
    autovacuum_vacuum_scale_factor  = 0.01,
    autovacuum_analyze_scale_factor = 0.02
);
```

Yalnızca `INSERT` alan tablolar ölü satır üretmez. PG 13+ bunları da eklenen satır sayısına göre temizler (`autovacuum_vacuum_insert_threshold`, `autovacuum_vacuum_insert_scale_factor`); amaç satırları erken dondurmak ve Index Only Scan'i verimli tutmaktır.

### Ne Kadar Hızlı Çalışır?

Autovacuum diski boğmamak için bilerek yavaşlar. Okuduğu ve değiştirdiği her sayfa için puan toplar; puan sınıra ulaşınca kısa süre uyur:

| Ayar | Varsayılan | Anlamı |
|---|---|---|
| `vacuum_cost_page_hit` | 1 | Sayfa bellekte bulundu |
| `vacuum_cost_page_miss` | 2 (PG 13: 10) | Sayfa diskten okundu |
| `vacuum_cost_page_dirty` | 20 | Sayfa değiştirildi, diske yazılacak |
| `autovacuum_vacuum_cost_limit` | -1 (`vacuum_cost_limit` = 200) | Uyumadan önce toplanacak puan |
| `autovacuum_vacuum_cost_delay` | 2 ms | Uyku süresi |

Varsayılanda her 2 ms'de en fazla 200 / 20 = 10 sayfa değiştirilebilir. Bu, tüm sunucu için kabaca **40 MB/sn** üst sınır demektir. Hızlı SSD'de bu çok düşüktür; sınırı 1000–2000'e çıkarmak yaygın bir başlangıçtır.

> [!WARNING]
> **`autovacuum_max_workers` değerini artırmak tek başına temizliği hızlandırmaz.** Puan sınırı çalışan süreçler arasında paylaşılır: süreç sayısı ikiye katlanırsa her biri yarı hızda çalışır. Önce `autovacuum_vacuum_cost_limit` artırılmalıdır. Çok sayıda büyük tablonuz varsa ikisini birlikte artırın.

Tabloya özel `autovacuum_vacuum_cost_limit` veya `autovacuum_vacuum_cost_delay` verilirse, o tabloyu temizleyen süreç bu paylaşımın dışında kalır.

### Bellek

Ölü satırların adresleri bellekte tutulur. Bellek dolarsa indeksler birden fazla kez taranır ve temizlik uzar. Autovacuum `autovacuum_work_mem` kullanır; `-1` ise `maintenance_work_mem` (varsayılan 64 MB) geçerlidir. Bu bellek **her süreç için ayrıdır**: 3 süreç × 1 GB = 3 GB.

`VACUUM VERBOSE` çıktısında `index scans` değeri 1'den büyükse belleği artırın. PG 17+ bu adresleri çok daha az bellekte tuttuğu için sorun seyrek görülür.

### PG 19'daki Yenilikler
*   Tablolar bir puana göre öncelik sırasına konur. Sırayı `pg_stat_autovacuum_scores` görünümü gösterir.
*   Autovacuum, indeksleri paralel temizleyebilir: `autovacuum_max_parallel_workers` (varsayılan 0, yani kapalı).

---

## 4. İzleme

### Hangi Tabloda Ne Durumda?

```sql
SELECT relname, n_live_tup, n_dead_tup,
       round(100.0 * n_dead_tup / nullif(n_live_tup + n_dead_tup, 0), 1) AS olu_yuzde,
       last_autovacuum, autovacuum_count, last_autoanalyze
FROM pg_stat_user_tables
ORDER BY n_dead_tup DESC
LIMIT 20;
```

*   **`olu_yuzde` %20'nin çok üstünde, `last_autovacuum` eski:** Autovacuum tabloya sıra getiremiyor veya eşiğe ulaşılmamış.
*   **`last_autovacuum` çok yeni, `n_dead_tup` yine yüksek:** Temizlik çalışıyor ama satırları silemiyor. Bir şey engelliyor (Bölüm 5).
*   **Küçük tabloda yüksek yüzde:** Önemsizdir.

### Şu Anda Çalışan Temizlikler

```sql
SELECT p.pid, p.relid::regclass AS tablo, p.phase,
       round(100.0 * p.heap_blks_scanned / nullif(p.heap_blks_total, 0), 1) AS taranan_yuzde,
       now() - a.xact_start AS sure
FROM pg_stat_progress_vacuum p
JOIN pg_stat_activity a USING (pid);
```

### Loga Yazdırma

```sql
ALTER SYSTEM SET log_autovacuum_min_duration = '1min';   -- 1 dakikadan uzun süren temizlikler
SELECT pg_reload_conf();
```

---

## 5. Autovacuum Çalışıyor Ama Ölü Satırlar Azalmıyor

`VACUUM` bir satırı ancak **hiçbir açık işlem ona ihtiyaç duymuyorsa** silebilir. Tek bir unutulmuş işlem, ilgisiz tablolarda bile temizliği durdurabilir. Belirtisi `VACUUM VERBOSE` çıktısındadır (PG 15+, kısaltılmış örnek):

```text
tuples: 0 removed, 6200000 remain, 1200000 are dead but not yet removable
removable cutoff: 8812345, which was 415230 XIDs old when operation ended
```

`dead but not yet removable` yüksekse ayarlarla uğraşmayın, engelleyeni bulun:

```sql
SELECT backend_type AS tur, pid::text AS kim, age(backend_xmin) AS yas,
       state || ' | ' || left(query, 60) AS ayrinti
FROM pg_stat_activity
WHERE backend_xmin IS NOT NULL AND pid <> pg_backend_pid()
UNION ALL
SELECT 'prepared transaction', gid, age(transaction), database::text
FROM pg_prepared_xacts
UNION ALL
SELECT 'replication slot', slot_name::text, age(xmin), 'aktif: ' || active::text
FROM pg_replication_slots
WHERE xmin IS NOT NULL
ORDER BY yas DESC;
```

En üstteki kayıt en olası suçludur:

| Tür | Neden | Çözüm |
|---|---|---|
| `client backend`, `idle in transaction` | Uygulama `BEGIN` açıp `COMMIT` etmemiş | `pg_terminate_backend(pid)`; kalıcı çözüm `idle_in_transaction_session_timeout` |
| `client backend`, `active` | Saatler süren rapor veya yedek (`pg_dump`) | Raporu replikaya taşıyın veya bitmesini bekleyin |
| `walsender` | Standby'da uzun sorgu ve `hot_standby_feedback = on` | Standby'daki sorguyu sonlandırın veya süresini sınırlayın |
| `prepared transaction` | Yarım kalmış iki aşamalı işlem | `COMMIT PREPARED` veya `ROLLBACK PREPARED` |
| `replication slot` | Bağlantısı kopmuş tüketici | Tüketiciyi düzeltin; kullanılmıyorsa slot'u silin |

> [!NOTE]
> Autovacuum, şema değişikliği gibi çakışan bir kilit istendiğinde kendini **iptal eder** (logda `canceling autovacuum task`). Bir tabloda sürekli `ALTER TABLE`, `LOCK TABLE` veya elle `ANALYZE` çalışıyorsa temizlik hiç tamamlanamayabilir. XID tükenmesini önlemek için başlatılan temizlik ise kendini iptal etmez.

---

## 6. ANALYZE ve İstatistikler

Query Planner, indeks mi yoksa Seq Scan mi kullanacağına veri dağılımı istatistiklerine bakarak karar verir. `ANALYZE` tablodan rastgele örnek alıp bu istatistikleri günceller. Tüm tabloyu okumadığı için büyük tablolarda bile genellikle kısa sürer.

```sql
ANALYZE urunler;
ANALYZE urunler (kategori_id, fiyat);   -- Yalnızca belirli sütunlar
```

Autovacuum bunu da kendiliğinden yapar. Şu durumlarda **elle** çalıştırın:

*   **Toplu yükleme sonrası:** Yükleme ile ilk sorgu arasında autovacuum'un sırası gelmeyebilir. Planlayıcı tabloyu hâlâ boş veya küçük sanıp Nested Loop seçebilir.
*   **Geçici tablolar:** Autovacuum başka oturumun geçici tablosuna erişemez. Büyük bir geçici tabloyu doldurduktan sonra `ANALYZE` edin.
*   **Bölümlenmiş (partitioned) ana tablolar:** Autovacuum yalnızca bölümleri analiz eder, ana tabloyu **etmez**. Zamanlanmış bir iş ile `ANALYZE ana_tablo;` çalıştırın.
*   **`pg_restore` veya büyük sürüm yükseltmesi sonrası:** `vacuumdb --all --analyze-in-stages` kullanışlı ilk istatistikleri çabuk üretir.

---

## 7. Sık Yapılan Hatalar

*   **Autovacuum'u "sistemi yavaşlatıyor" diye kapatmak:** Yük kaybolmaz, birikir. Sonunda tablo şişer ve XID koruması için zorunlu temizlik, en uygunsuz saatte başlar.
*   **Her gece tüm veritabanına `VACUUM FULL`:** Tabloları gereksiz kilitler ve çok WAL üretir. Tablo ertesi gün aynı boş alana yeniden ihtiyaç duyar.
*   **Sık güncellenen sütuna gereksiz indeks eklemek:** Güncelleme indeksleri de yazmak zorunda kalır, hem tablo hem indeks hızlı şişer.
*   **Milyonlarca satırı tek `DELETE` ile silmek:** Uzun işlem diğer tabloların temizliğini de durdurur. 10–50 binlik parçalar halinde silin, her parçayı ayrı `COMMIT` edin.
*   **Şişme gördüğünde yalnızca tabloyu küçültmek:** Neden (uzun işlem, seyrek autovacuum) giderilmezse tablo yeniden şişer.
