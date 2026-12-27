# PostgreSQL Optimizer İstatistikleri ve Sorgu Planlayıcı Mühendisliği (Optimizer & Extended Statistics)

PostgreSQL sorgu planlayıcısı maliyet tabanlıdır (Cost-Based Optimizer - CBO). Bir sorgu çalıştırıldığında planlayıcı, tablolardaki verilerin disk üzerindeki dağılımını, tekillik oranlarını ve korelasyonlarını bilmeden doğru bir yürütme planı (Execution Plan) seçemez. Eğer istatistikler eksik veya yanıltıcıysa, planlayıcı 10 satır beklediği bir sorguda 10 milyon satırla karşılaşır; uygun bir `Hash Join` yerine felaketle sonuçlanan bir `Nested Loop` seçer veya belleği az hesapladığı için hash tablosu diske taşar (spill to disk).

Bu bölümde; `pg_statistic` / `pg_stats` iç yapısı, çok sütunlu korelasyon tuzakları, Genişletilmiş İstatistikler (**Extended Statistics**) ve planlayıcıyı kontrol altına alma teknikleri incelenmektedir.

---

## 1. İstatistik Motorunun Kalbi: `pg_stats` Anatomisi

PostgreSQL, `ANALYZE` komutu çalıştığında her tablodan rastgele satır örneği toplar (yaklaşık `300 × default_statistics_target` satır), bunlardan sık değer listesi ve histogram çıkarır ve bunu `pg_statistic` kataloğuna yazar. Bu veriler `pg_stats` görünümü üzerinden incelenir:

```sql
SELECT 
    attname AS sutun_adi,
    null_frac AS null_orani,
    avg_width AS ortalama_bayt,
    n_distinct AS tekil_deger_tahmini,
    correlation AS disk_korelasyonu
FROM pg_stats
WHERE tablename = 'siparisler' AND attname = 'durum';
```

### 1.1. Kritik Metriklerin Anlamı

| Alan Adı | Değer Aralığı / Anlamı | Planlayıcı Kararına Etkisi |
| :--- | :--- | :--- |
| **`n_distinct`** | `>= 0`: Sabit tekil sayı (örn: 5 durum).<br>`< 0`: Toplam satır sayısına oran (`-1.0` = %100 tekil / PK). | Hash Join bellek boyutunu ve Group By maliyetini belirler. |
| **`most_common_vals` (MCV)** | Sütunda en sık geçen değerlerin listesi. | Eşitlik (`=`) filtrelerinde kardinaliteyi doğrudan hesaplar. |
| **`most_common_freqs` (MCF)** | MCV listesindeki değerlerin tabloda bulunma yüzdesi. | Örneğin durum='TAMAMLANDI' tablonun %85'i ise Index Scan yerine Seq Scan seçtirir. |
| **`histogram_bounds`** | MCV dışındaki değerleri, her birine yaklaşık eşit sayıda satır düşen kovalara bölen sınırlar. | Aralık sorgularında (`BETWEEN`, `>`, `<`) seçicilik (selectivity) hesaplar. |
| **`correlation`** | `-1.0` ile `+1.0` arası. Mantıksal sıra ile fiziksel disk sırasının uyumu. | `1.0`'e yakınsa doğrudan hızlı **Index Scan**, `0.0` ise dağınık disk blokları yüzünden **Bitmap Index Scan** seçilir. |

---

## 2. Varsayımsal Bağımsızlık Tuzağı (Independence Assumption)

PostgreSQL planlayıcısı varsayılan olarak **her sütunun birbirinden tamamen bağımsız olduğunu** kabul eder:

$$P(A \cap B) = P(A) \times P(B)$$

### Gerçek Hayat Felaket Senaryosu:
Bir otomobil ilan tablosunda `marka = 'Audi'` ve `model = 'A4'` filtreleri verildiğini düşünelim:
* Tabloda 1.000.000 araç var.
* `marka = 'Audi'` oranı %5'tir (50.000 satır).
* `model = 'A4'` oranı %1'dir (10.000 satır).
* Planlayıcı bağımsızlık varsayımı ile: $0.05 \times 0.01 = 0.0005$ (%0.05) yani **500 satır** geleceğini hesaplar.
* **Gerçekte:** A4 modellerinin neredeyse tamamı Audi'dir! Gerçek sonuç **10.000 satırdır (20 kat hata)!**

Planlayıcı 500 satır geleceğini zannettiği için diğer tabloyla birleşirken yanlışlıkla bir `Nested Loop` seçer ve sorgu saniyelerce hatta dakikalarca kilitlenir.

---

## 3. Çözüm: Genişletilmiş İstatistikler (`CREATE STATISTICS`)

PostgreSQL 10+ ile gelen `CREATE STATISTICS`, ilişkili sütunlar arasındaki çok boyutlu dağılımı planlayıcıya öğretir.

### 3.1. Fonksiyonel Bağımlılıklar (`dependencies`)

Bir sütunun değeri bilindiğinde diğer sütunun değerini tahmin etmeyi sağlar:

```sql
CREATE STATISTICS stat_araba_marka_model (dependencies) 
ON marka, model FROM arabalar;

ANALYZE arabalar;
```

Oluşan bağımlılık katsayısını inceleme:
```sql
SELECT stxname, stxddependencies FROM pg_statistic_ext_data d
JOIN pg_statistic_ext s ON s.oid = d.stxoid
WHERE s.stxname = 'stat_araba_marka_model';
-- Örnek çıktı: {"1 => 2": 0.02, "2 => 1": 0.99}
-- Sayılar tablodaki kolon numarasıdır (1 = marka, 2 = model).
-- "2 => 1": 0.99  →  model biliniyorsa marka %99 bellidir (tersi doğru değil)
-- PG 19 aynı bilgiyi JSON verir: [{"attributes": [2], "dependency": 1, "degree": 0.99}]
```

### 3.2. Çok Sütunlu Ortak Değerler (`mcv` - Multivariate Most Common Values, PG 12+)

Eşitlik ve aralık kombinasyonlarında iki sütunun birlikte hangi frekanslarla tekrar ettiğini kaydeder:

```sql
CREATE STATISTICS stat_musteri_sehir_ilce (mcv) 
ON il, ilce FROM musteriler;

ANALYZE musteriler;
```

Bu istatistik oluşturulduktan sonra `WHERE il = 'İstanbul' AND ilce = 'Kadıköy'` sorgusunda planlayıcının tahmini gerçeğe çok yaklaşır. Listeye girmeyen nadir çiftlerde hata sürebilir; bu durumda `ALTER STATISTICS stat_musteri_sehir_ilce SET STATISTICS 1000;` ile listeyi büyütün.

### 3.3. Çok Sütunlu Tekil Sayısı (`ndistinct`)

Birden fazla sütuna göre `GROUP BY` yapıldığında oluşacak grup sayısının tahminini düzeltir. Planlayıcı aksi halde sütunların tekil sayılarını çarpar ve grup sayısını abartır:

```sql
CREATE STATISTICS stat_musteri_il_ilce_nd (ndistinct)
ON il, ilce FROM musteriler;

ANALYZE musteriler;
-- Etkisini görmek için: EXPLAIN SELECT il, ilce, count(*) FROM musteriler GROUP BY il, ilce;
```

---

## 4. İstatistik Hassasiyetini Artırma (`STATISTICS TARGET`)

Varsayılan olarak `default_statistics_target = 100`'dür: sütun başına en fazla 100 sık değer ve 100 histogram aralığı tutulur (örneklenen satır sayısı değildir). Çok dengesiz (skewed) dağılıma sahip devasa tablolarda bu değer yetersiz kalabilir.

Tüm veritabanı genelinde artırmak `ANALYZE` süresini ve bellek tüketimini artırır. Bunun yerine yalnızca kritik ve dengesiz sütunlarda hedef artırılmalıdır:

```sql
-- Sadece bu kritik sütun için hedefi 100'den 1000'e çıkar
ALTER TABLE islemler ALTER COLUMN islem_kodu SET STATISTICS 1000;

-- Yeni örneklemi derle
ANALYZE islemler (islem_kodu);
```

---

## 5. İfade İstatistikleri (Expression Statistics)

PostgreSQL 14+, fonksiyonel ifadeler üzerinde de istatistik toplamayı destekler:

```sql
-- Ay bazında gruplanmış sipariş tarihi için genişletilmiş istatistik
-- İfade IMMUTABLE olmalıdır. Kolon timestamptz ise şöyle yazın:
--   date_trunc('month', siparis_tarihi AT TIME ZONE 'UTC')
CREATE STATISTICS stat_siparisler_aylik ON (date_trunc('month', siparis_tarihi)) FROM siparisler;
ANALYZE siparisler;
```

---

## 6. Acil Durum Plan Kilitleme: `pg_hint_plan`

Üretim ortamında acil bir performans krizinde istatistik güncellemesi yapmaya vakit yoksa veya planlayıcı inatla yanlış indeks/join seçiyorsa `pg_hint_plan` eklentisi ile sorguya doğrudan müdahale edilebilir. Eklenti paketi kurulu olmalıdır:

```sql
LOAD 'pg_hint_plan';  -- Yalnızca bu oturum. Kalıcı: shared_preload_libraries = 'pg_hint_plan' (restart)

/*+
    SeqScan(s)
    IndexScan(m idx_musteri_pk)
    Leading((s m))
    HashJoin(s m)
*/
SELECT s.id, m.ad
FROM siparisler s
JOIN musteriler m ON s.musteri_id = m.id
WHERE s.durum = 'BEKLEMEDE';
```

Bu mekanizma bir cankurtarandır; ancak kalıcı bir mimari çözüm değildir. Asıl yapılması gereken, istatistikleri ve şema tasarımını doğru inşa etmektir.
