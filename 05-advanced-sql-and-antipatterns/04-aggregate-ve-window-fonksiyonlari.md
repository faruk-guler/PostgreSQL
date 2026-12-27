# Aggregate, Window Fonksiyonları ve Gelişmiş Gruplama

PostgreSQL, analitik sorgular (OLAP) ve raporlama (BI) için veri ambarlarında (Data Warehouse) kullanılan çok güçlü özetleme ve bölümleme yeteneklerine sahiptir.

---

## 1. Aggregate (Özetleme) Fonksiyonları

Birden çok satırdaki veriyi matematiksel bir işlemden geçirerek **tek bir sonuç** döndüren fonksiyonlardır.

* `COUNT(*)`: Satır sayısını sayar.
* `SUM(kolon)`: Toplam değeri bulur.
* `AVG(kolon)`: Ortalamayı alır.
* `MAX(kolon)` / `MIN(kolon)`: En büyük ve en küçük değerleri bulur.
* `STDDEV(kolon)`: Standart sapmayı hesaplar.

> [!WARNING]
> Aggregate fonksiyonlar (`min`, `max`, `avg`, `sum`, `stddev`) sorgunun **WHERE** kısmında doğrudan kullanılamaz. Alt sorgu kullanmak gerekir.

```sql
-- YANLIŞ: Bu çalışmaz
SELECT city FROM weather WHERE temp_lo = max(temp_lo);

-- DOĞRU: Alt sorgu ile
SELECT city FROM weather
    WHERE temp_lo = (SELECT max(temp_lo) FROM weather);
```

### GROUP BY ve HAVING

```sql
-- Her şehir için en yüksek sıcaklık
SELECT city, max(temp_lo)
    FROM weather
    GROUP BY city;

-- HAVING ile gruplama sonrası filtre
SELECT city, max(temp_lo)
    FROM weather
    GROUP BY city
    HAVING max(temp_lo) < 40;

-- WHERE (önceden) + HAVING (sonradan) birlikte
SELECT city, max(temp_lo)
    FROM weather
    WHERE city LIKE 'S%'    -- Gruplamadan önce filtreler
    GROUP BY city
    HAVING max(temp_lo) < 40; -- Gruplamadan sonra filtreler
```

**WHERE vs HAVING farkı:** WHERE gruplamadan önceki satırları seçer. HAVING ise GROUP BY ile gruplama yapıldıktan sonra grupları süzer.

---

## 2. Window (Bölümleme) Fonksiyonları

Window fonksiyonları, birbiriyle ilişkili satırları seçerek oluşturulan alt gruplar üzerinde çeşitli hesaplamalar yapabilir. Aggregate fonksiyonlardan farkı: **satırları tek satıra indirgemez**, orijinal satırları koruyarak yanlarına ek bilgi ekler.

### Neden Kullanılır?

"Her personelin adını, departmanındaki en yüksek maaşı ve bu maaşa olan farkını getir" gibi soruları alt sorguya gerek kalmadan çözer:

```sql
SELECT
    ad,
    departman,
    maas,
    MAX(maas) OVER (PARTITION BY departman) AS departman_en_yuksek,
    MAX(maas) OVER (PARTITION BY departman) - maas AS fark
FROM personel;
```

`LAG()` ve `LEAD()` ise önceki veya sonraki satırın değerini getirir; aydan aya büyüme oranı hesaplamak için uygundur.

### OVER ve PARTITION BY

```sql
-- Her departmandaki her kişinin maaşı + departman ortalaması
SELECT depname, empno, salary, 
       avg(salary) OVER (PARTITION BY depname) 
FROM empsalary;

-- Çıktı:
--  depname   | empno | salary |          avg
-- -----------+-------+--------+-----------------------
--  develop   |    11 |   5200 | 5020.0000000000000000
--  develop   |     7 |   4200 | 5020.0000000000000000
--  personnel |     5 |   3500 | 3700.0000000000000000
--  sales     |     1 |   5000 | 4866.6666666666666667
```

### Sıralama (rank, row_number, dense_rank)

```sql
-- Departman içinde maaş sıralaması
SELECT depname, empno, salary,
       rank() OVER (PARTITION BY depname ORDER BY salary DESC)
FROM empsalary;

-- Çıktı:
--  develop   |     8 |   6000 |    1
--  develop   |    10 |   5200 |    2
--  develop   |    11 |   5200 |    2  (eşit - 3.lük yok)
--  develop   |     9 |   4500 |    4
```

### Bölümsüz Window (Tüm tablo üzerinde)

```sql
-- Tüm tablonun toplamını her satıra ekle
SELECT salary, sum(salary) OVER () FROM empsalary;

-- Kümülatif toplam (ORDER BY ile, PARTITION BY olmadan)
SELECT salary, sum(salary) OVER (ORDER BY salary) FROM empsalary;
-- Çıktı: 3500→3500, 3900→7400, 4200→11600...
```

### Birden Fazla Window Fonksiyonu — WINDOW Tanımı

```sql
-- Aynı partition'ı birden fazla fonksiyonda kullanmak
SELECT sum(salary) OVER w, avg(salary) OVER w
  FROM empsalary
  WINDOW w AS (PARTITION BY depname ORDER BY salary DESC);
```

### Window Fonksiyonları Kataloğu

| Fonksiyon | Açıklama |
|---|---|
| `row_number()` | Bölüm içindeki satır numarası (1'den başlar) |
| `rank()` | Sıralama (eşit değerlerde boşluk bırakır: 1,2,2,4) |
| `dense_rank()` | Sıralama (eşit değerlerde boşluk bırakmaz: 1,2,2,3) |
| `percent_rank()` | Yüzdesel sıralama: `(rank()-1) / (toplam-1)` |
| `cume_dist()` | Kümülatif dağılım değeri |
| `ntile(n)` | Bölümü n eşit parçaya böler |
| `lag(value, offset)` | Önceki satırın değeri |
| `lead(value, offset)` | Sonraki satırın değeri |
| `first_value(value)` | Bölümdeki ilk değer |
| `last_value(value)` | Bölümdeki son değer |
| `nth_value(value, n)` | Bölümdeki n.inci değer |

> [!WARNING]
> **`last_value()` tuzağı:** `ORDER BY` yazıldığında varsayılan çerçeve bölümün başından **o anki satıra kadardır**. Bu yüzden `last_value()` bölümün sonunu değil, o anki satırın değerini verir. Çerçeveyi genişletin:
>
> ```sql
> SELECT depname, empno, salary,
>        last_value(salary) OVER (
>            PARTITION BY depname ORDER BY salary DESC
>            ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
>        ) AS en_dusuk
> FROM empsalary;
> ```
>
> `nth_value()` için de aynısı geçerlidir.

> [!TIP]
> PG 19+ sürümünde `lag`, `lead`, `first_value`, `last_value` ve `nth_value` fonksiyonları `IGNORE NULLS` kabul eder: `last_value(fiyat) IGNORE NULLS OVER (...)` boş günlerde son bilinen fiyatı getirir.

---

## 3. GROUPING SETS — Özelleştirilmiş Alt Toplamlar

Aynı tablodan birden fazla boyutta özet gerektiğinde (hem marka, hem beden, hem genel toplam) eskiden ayrı sorgular `UNION ALL` ile birleştirilir ve tablo her biri için yeniden taranırdı. `GROUPING SETS`, `ROLLUP` ve `CUBE` bunu **tek taramada** yapar.

Tek bir `GROUP BY` içinde **farklı kombinasyonlardan oluşan birden fazla gruplamayı** aynı anda çalıştırır.

```sql
SELECT yil, ay, urun, SUM(satis)
FROM satislar
GROUP BY GROUPING SETS (
    (yil, urun),  -- Yıl + ürüne göre toplam
    (ay),         -- Sadece aya göre toplam
    ()            -- Genel toplam
);
```

---

## 4. ROLLUP — Hiyerarşik Alt Toplamlar

Hiyerarşik (büyükten küçüğe) kümülatif toplamlar alır.

```sql
SELECT yil, ay, sum(satis) 
FROM satislar
GROUP BY ROLLUP (yil, ay);
```

Yukarıdaki komut arka planda şunu yapar: `GROUPING SETS ((yil, ay), (yil), ())`. (Önce aya göre, sonra o yılın genel toplamı, en son da tüm yılların genel toplamı).

---

## 5. CUBE — Tüm Kombinasyonlar

Verilen kolonların **ihtimal dahilindeki tüm çapraz varyasyonları** için alt toplam alır.

```sql
SELECT marka, beden, sum(satis)
FROM satislar
GROUP BY CUBE (marka, beden);
```

Arka plandaki karşılığı: `GROUPING SETS ((marka, beden), (marka), (beden), ())`. Hem markalara göre toplamı, hem bedenlere göre toplamı, hem marka+beden kesişimini hem de genel toplamı verir.
