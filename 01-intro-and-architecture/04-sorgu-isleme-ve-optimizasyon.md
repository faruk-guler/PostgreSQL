# Sorgu İşleme (Query Processing) ve Optimizasyon Mimarisi

> **Bölüm Kapsamı:** Bir SQL sorgusunun geçtiği 5 aşama: Parser, Analyzer, Rewriter, Planner ve Executor

---

İstemci bir SQL sorgusu gönderdiğinde, o bağlantıya ayrılmış **Backend Process** (Arka Uç Süreci) sorguyu sırasıyla beş aşamadan geçirir:

```mermaid
graph TD
    Client([İstemci / Uygulama]) -->|SQL Metni| Parser
    subgraph Backend Process
        Parser[1. Parser: Sözdizim Ayrıştırma] -->|Parse Tree| Analyzer[2. Analyzer: Anlamsal Analiz]
        Analyzer -->|Query Tree| Rewriter[3. Rewriter: Kural & View Çözümleme]
        Rewriter -->|Dönüştürülmüş Query Tree| Planner[4. Planner/Optimizer: Plan Ağacı]
        Planner -->|Plan Tree| Executor[5. Executor: Yürütme Motoru]
    end
    Executor <--> BufferMgr[(Buffer Manager / RAM)]
    BufferMgr <--> Storage[(Disk / $PGDATA)]
```

---

## 1. Parser (Ayrıştırıcı)

Parser düz SQL metnini alır, dilbilgisini denetler ve bir **Ayrıştırma Ağacı (Parse Tree)** üretir.

* **Sözdizimi denetimi:** Yazım hatası varsa işlemi durdurur. Örneğin `FROM` yerine `FORM` yazarsanız `syntax error` alırsınız.
* **Kaynak kod:** Ağaç, `parsenodes.h` dosyasındaki `SelectStmt`, `InsertStmt` gibi C yapılarından oluşur.

> [!NOTE]
> Bu aşamada anlam denetimi yapılmaz. Tablo veya sütun gerçekte olmasa bile sözdizimi doğruysa Parser hata vermez; bunu Analyzer yakalar.

## 2. Analyzer (Analizör)

Analyzer, sistem kataloglarına (`pg_class`, `pg_attribute`, `pg_type`) başvurarak **anlamsal analiz** yapar:

* Sorgudaki tablo ve sütunlar gerçekten var mı?
* Veri tipleri ve fonksiyon argümanları uyuşuyor mu?
* `SELECT *` ifadesini tablonun gerçek sütun listesine genişletir.

Sonuç, kök düğümü `Query` olan bir **Sorgu Ağacıdır (Query Tree)**:

* `targetList`: İstenen sütunlar
* `rtable` (Range Table): Kullanılan tablolar ve view'lar
* `jointree`: `FROM` ve `WHERE` bölümlerinin birleşim ağacı
* `sortClause`: Sıralama kuralları

> [!NOTE]
> Tablo erişim izinleri (`SELECT`, `UPDATE` vb.) bu aşamada değil, yürütme başlarken denetlenir. Bu sayede önceden hazırlanmış bir sorgu, izin sonradan kaldırılmışsa çalışmaz.

## 3. Rewriter (Yeniden Yazıcı)

Rewriter, sorgu ağacını sistem kataloğunda saklanan kurallara (`pg_rewrite` tablosu; okunur hali `pg_rules`) göre dönüştürür.

En yaygın görevi **view genişletmedir**: `SELECT * FROM active_users_view` sorgusunda view'ın arkasındaki asıl sorguyu (`SELECT ... FROM users WHERE is_active = true`) alt sorgu olarak ağaca yerleştirir. Yani view'ın kendisi veri saklamaz ve sorguyu tek başına hızlandırmaz. Satır bazlı güvenlik (RLS) politikaları da bu aşamada sorguya koşul olarak eklenir.

View genişledikten sonra Planner, dışarıdaki koşulu çoğunlukla view'ın içine indirebilir:

```sql
CREATE VIEW active_users_view AS SELECT * FROM users WHERE is_active = true;

SELECT * FROM active_users_view WHERE id = 42;
-- Planner'ın gördüğü: SELECT * FROM users WHERE is_active = true AND id = 42;
-- id üzerindeki indeks kullanılabilir
```

View'ın içinde `LIMIT` varsa koşul içeri indirilemez, çünkü sonuç değişirdi. Pencere fonksiyonunda (`OVER`) yalnızca `PARTITION BY` sütunlarına ait koşullar indirilebilir. Bu durumlarda önce view'ın tamamı hesaplanır, filtre sonra uygulanır.
## 4. Planner / Optimizer (Planlayıcı ve İyileştirici)

Planner, sorguyu çalıştırmanın en ucuz yolunu arar ve bir **Plan Ağacı (Plan Tree)** üretir.

* **İstatistikler:** `pg_statistic` tablosundaki veri dağılımı, NULL oranı, histogram ve en sık geçen değerleri (MCV) kullanır.
* **Erişim yolu:** Sequential Scan, Index Scan ve Bitmap Scan arasından seçim yapar.
* **Join algoritması:** Nested Loop, Hash Join ve Merge Join arasından en düşük maliyetli olanı seçer.
* **Maliyet:** Disk (`seq_page_cost`, `random_page_cost`) ve CPU maliyetlerini toplar, toplamı en düşük planı seçer.

> [!TIP]
> Planner'ın seçtiği yolu görmek için sorgunun başına `EXPLAIN` ekleyin.

### 4.1. Maliyet Nasıl Hesaplanır?

Maliyet milisaniye değildir; "bir sayfayı sıralı okumak = 1" kabul edilen bir puandır. 10.000 sayfa ve 1.000.000 satırlık bir tabloda iki yolu karşılaştıralım:

```text
Seq Scan (tek koşullu):
  10.000 sayfa    × 1.0    (seq_page_cost)      = 10.000
  1.000.000 satır × 0.01   (cpu_tuple_cost)     = 10.000
  1.000.000 satır × 0.0025 (cpu_operator_cost)  =  2.500
                                        Toplam  = 22.500

Index Scan (tek satır):
  1 indeks sayfası × 4.0   (random_page_cost)   =  4.0
  1 tablo sayfası  × 4.0   (random_page_cost)   =  4.0
  indekste iniş ve CPU                          = ~0.4
                                        Toplam  = ~8.4
```

Tek satır için indeks açık ara ucuzdur. Ancak dönecek satır sayısı arttıkça her satır için ayrı bir rastgele okuma gerekebilir. Birkaç bin dağınık satırdan sonra Index Scan'in maliyeti 22.500'ü geçer ve tüm tabloyu okumak daha ucuz olur. **"İndeks varken neden kullanmıyor?"** sorusunun cevabı çoğunlukla budur.

### 4.2. Aynı Sorgu, Farklı Planlar

Test veritabanında deneyin:

```sql
CREATE TABLE musteri_deneme AS
SELECT g AS id, 'Musteri ' || g AS ad FROM generate_series(1, 50000) g;
ALTER TABLE musteri_deneme ADD PRIMARY KEY (id);

CREATE TABLE siparis_deneme AS
SELECT g AS id, 1 + g % 50000 AS musteri_id,
       CASE WHEN g % 1000 = 0 THEN 'BEKLIYOR' ELSE 'TAMAMLANDI' END AS durum,
       repeat('x', 40) AS aciklama
FROM generate_series(1, 1000000) g;
ALTER TABLE siparis_deneme ADD PRIMARY KEY (id);
CREATE INDEX ON siparis_deneme (durum);

ANALYZE musteri_deneme;
ANALYZE siparis_deneme;
```

**Değer değişince tarama yöntemi değişir:**

```sql
EXPLAIN SELECT * FROM siparis_deneme WHERE durum = 'BEKLIYOR';     -- Satırların %0,1'i
EXPLAIN SELECT * FROM siparis_deneme WHERE durum = 'TAMAMLANDI';   -- Satırların %99,9'u
```

İlkinde indeks kullanılır (Index Scan veya Bitmap Heap Scan), ikincisinde Seq Scan. Sorgu metni aynıdır; farkı yaratan, `ANALYZE` ile toplanan sık değer listesidir.

**Satır sayısı değişince join yöntemi değişir:**

```sql
EXPLAIN SELECT * FROM siparis_deneme s JOIN musteri_deneme m ON m.id = s.musteri_id
WHERE s.id = 42;                       -- Tek satır: Nested Loop

EXPLAIN SELECT * FROM siparis_deneme s JOIN musteri_deneme m ON m.id = s.musteri_id;
                                       -- Milyon satır: Hash Join
```

| Join | Uygun olduğu durum | Kötüye gittiği durum |
|---|---|---|
| Nested Loop | Dış taraf az satır, iç tarafta indeks var | Dış taraf beklenenden çok satır döndürürse: iç taraf milyonlarca kez aranır |
| Hash Join | Büyük tablolar, `=` koşulu | Hash tablosu belleğe sığmazsa diske taşar |
| Merge Join | İki taraf da zaten sıralı (indeksten) | Sıralama gerekiyorsa pahalıdır |

```sql
DROP TABLE siparis_deneme, musteri_deneme;
```

### 4.3. Planner Neden Yanılır?

Planner'ın hesabı doğrudur, yanlış olan çoğunlukla **satır sayısı tahminidir**. `EXPLAIN ANALYZE` çıktısında tahmini `rows` ile gerçek `rows` arasında 10 kattan fazla fark varsa nedeni arayın:

| Neden | Örnek | Çözüm |
|---|---|---|
| İstatistik eski | Toplu yükleme yeni bitti | `ANALYZE tablo;` |
| Sütun fonksiyon içinde | `WHERE lower(eposta) = '...'` | `CREATE INDEX ON tablo (lower(eposta));` ardından `ANALYZE` |
| Sütunlar birbirine bağlı | `il = 'İzmir' AND ilce = 'Bornova'` | `CREATE STATISTICS` |
| Değer dağılımı çok dengesiz | Bir müşteri tüm siparişlerin yarısına sahip | Sütunda `SET STATISTICS 1000`, sonra `ANALYZE` |

Fonksiyon örneğinde Planner'ın elinde istatistik yoktur ve sabit bir varsayım kullanır: `=` koşulunda satırların %0,5'i. 1 milyon satırda bu 5.000 satırlık bir tahmin demektir; gerçekte 1 satır dönebilir. İfade indeksi hem erişim yolu hem istatistik sağlar.

### 4.4. Hazır Sorgular (Prepared Statement) ve Plan Önbelleği

Sürücüler çoğu zaman sorguyu parametreyle hazırlar. Bu durumda Parser, Analyzer ve Rewriter **bir kez** çalışır; plan ise iki türlü olabilir:

* **Özel plan (custom):** Her çalıştırmada parametrenin gerçek değerine göre yeniden planlanır.
* **Genel plan (generic):** Değere bakılmadan bir kez yapılır ve tekrar kullanılır.

PostgreSQL ilk **5** çalıştırmada özel plan yapar, sonra genel planın maliyetini bunların ortalamasıyla karşılaştırır. Genel plan belirgin biçimde pahalı değilse ona geçer. Belirtisi tipiktir: *"Sorgu ilk birkaç seferde hızlı, sonra birden yavaşlıyor."* Değerleri dengesiz dağılmış sütunlarda görülür.

```sql
-- Oturumdaki hazır sorgular hangi planı kullanmış? (PG 14+)
SELECT name, generic_plans, custom_plans FROM pg_prepared_statements;

-- Genel planı parametre vermeden görmek (PG 16+)
EXPLAIN (GENERIC_PLAN) SELECT * FROM siparisler WHERE durum = $1;

-- Sorun genel plansa her zaman özel plan kullan
ALTER ROLE web_uygulamasi SET plan_cache_mode = 'force_custom_plan';
```

Özel planın bedeli, her çalıştırmada yeniden planlama süresidir. Bu yüzden tüm sunucuda değil, sorunlu rolde veya oturumda kullanın.

### 4.5. Çok Tablolu Sorgular

Tablo sayısı arttıkça olası join sıralaması katlanarak çoğalır. Planner bunu iki sınırla denetler:

* **`join_collapse_limit` ve `from_collapse_limit` (varsayılan 8):** Açık `JOIN` yazılmış daha fazla tabloda, tüm sıralamalar denenmez; yazdığınız sıra kısmen korunur.
* **`geqo_threshold` (varsayılan 12):** Bu sayıdan itibaren tüm olasılıklar yerine genetik algoritma ile iyi bir plan aranır. Plan her zaman en iyisi olmayabilir.

10–15 tabloyu birleştiren bir raporda planlama süresi (`Planning Time`) kabul edilebilirse bu oturumda sınırları yükseltmek daha iyi plan bulabilir: `SET join_collapse_limit = 12; SET from_collapse_limit = 12;`
## 5. Executor (Yürütücü / İşletici)

Executor, plan ağacını düğüm düğüm çalıştırır (Volcano / Iterator modeli).

1. **İhtiyaç kadar çalışma:** Her düğüm, üstteki düğüm istedikçe satır üretir (`ExecProcNode`). `LIMIT 10` altındaki bir tarama 10 satırdan sonra durur. Sıralama (`Sort`) gibi düğümler ise ilk satırı vermeden önce girdinin tamamını okumak zorundadır.
2. **Buffer Manager:** Executor diske doğrudan gitmez; 8 KB'lık sayfaları `shared_buffers` üzerinden ister. Sayfa bellekte yoksa diskten okunur.
3. **Çalışma belleği:** `ORDER BY`, `DISTINCT` ve Hash Join için `work_mem` kullanılır. Sınır aşılırsa diskte geçici dosyalar (`pgsql_tmp`) açılır.
4. **Satır görünürlüğü:** Aynı veriye eşzamanlı erişimde hangi satır sürümünün görüneceğini **MVCC** kuralları belirler.

`LIMIT` kullanırken birinci madde önemlidir. `ORDER BY tarih DESC LIMIT 10` sorgusunda `tarih` indeksi varsa Executor indeksten 10 satır okuyup durur. İndeks yoksa tabloyu baştan sona okur; yalnızca en iyi 10 satırı bellekte tutar (`top-N heapsort`).

---

## 6. Hata Hangi Aşamadan Geliyor?

Hata mesajı, sorunun hangi aşamada çıktığını ve nereye bakmanız gerektiğini gösterir:

| Aşama | Örnek mesaj | SQLSTATE | Bakılacak yer |
|---|---|---|---|
| Parser | `syntax error at or near "FORM"` | 42601 | Yazım |
| Analyzer | `relation "siparis" does not exist` | 42P01 | Tablo adı, `search_path` |
| Analyzer | `column "tutar" does not exist` | 42703 | Sütun adı, çift tırnakla yazılmış büyük harf |
| Analyzer | `operator does not exist: integer = text` | 42883 | Veri tipi uyuşmazlığı |
| Executor (başlangıç) | `permission denied for table siparisler` | 42501 | `GRANT` |
| Executor | `division by zero` | 22012 | Veri |
| Executor | `canceling statement due to statement timeout` | 57014 | Yavaş sorgu veya kilit beklemesi |

Son iki satırdaki gibi yürütme hataları veriye bağlıdır: sorgu testte çalışıp üretimde hata verebilir.

---

## 7. Süre Nerede Harcanıyor?

`EXPLAIN ANALYZE` çıktısının sonunda iki süre bulunur:

```text
Planning Time: 0.210 ms
Execution Time: 1840.552 ms
```

* **Execution yüksek:** Olağan durum. Plandaki en çok süre harcayan düğüme ve yanlış satır tahminlerine bakın.
* **Planning yüksek (onlarca ms):** Çok sayıda join, yüzlerce bölümü (partition) olan tablo veya aşırı indeks olabilir. Sık çalışan sorguda hazır sorgu kullanın.
* **İkisi de düşük ama uygulama yavaş:** Süre veritabanında geçmiyordur. Ağ gecikmesi, sonucun aktarılması veya aynı sorgunun döngü içinde binlerce kez çağrılması (N+1) olabilir.

---

## 8. Sık Yapılan Hatalar

* **Her Seq Scan'i sorun saymak:** Küçük tabloda veya satırların çoğu isteniyorsa en hızlı yoldur.
* **`enable_seqscan = off` ayarını üretimde bırakmak:** Yalnızca "indeks kullansaydı ne olurdu?" sorusunu denemek içindir.
* **Planı boş test veritabanında incelemek:** Plan veri miktarına ve dağılımına bağlıdır. Üretime benzer veride deneyin.
* **SSD'de `random_page_cost` değerini 4.0 bırakmak:** İndeksler gereğinden pahalı görünür.
* **İndeksli sütunu işleme sokmak:** `WHERE tarih::date = '2026-01-15'` indeksi kullanamaz. Bunun yerine aralık yazın: `WHERE tarih >= '2026-01-15' AND tarih < '2026-01-16'`
