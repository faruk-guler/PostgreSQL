# Tablo Bölümlendirme (Partitioning)

PostgreSQL'de Partitioning (Bölümlendirme), milyonlarca veya milyarlarca satırdan oluşan devasa bir tablonun mantıksal olarak tek bir tablo gibi görünürken, fiziksel (diskte) olarak daha küçük alt tablolara (parçalara) ayrılmasıdır. (Divide and Conquer - Böl ve Yönet mantığıdır).

## 1. Neden Kullanmalıyız? (Avantajları)

1.  **Sorgu Performansı (Partition Pruning):** Bir sorgu attığınızda, PostgreSQL sadece ilgili parçayı okur. Diğer devasa parçaları (Partition) hiç taramaz.
2.  **Toplu Veri Silme (Drop Partition):** 100 milyon satırlık eski bir veriyi `DELETE` ile silmek saatler sürer ve tablonun şişmesine (Bloat) neden olur. Partitioning ile ilgili eski veri parçasını tablodan ayırmak (`DETACH`) veya düşürmek (`DROP TABLE`) saniyeler sürer ve anında diskte yer açar.
3.  **İndeks Yönetimi:** İndeks boyutları devasa boyutlara çıkmaz, her parçanın kendi daha küçük indeksi olur ve bu indeksler belleğe (RAM) çok rahat sığar.
4.  **Data Aging (Veri Yaşlandırma):** Eski yılları barındıran parçaları yavaş ve ucuz disklere, son 1 ayın verisini barındıran parçaları hızlı (NVMe SSD) disklere koyabilirsiniz.

---

## 2. Bölümlendirme Yöntemleri

PostgreSQL, Declarative Partitioning (Bildirimsel Bölümlendirme) özelliği ile üç farklı yöntemi destekler:

### RANGE (Aralık) Bölümlendirmesi
En çok kullanılan yöntemdir. Genellikle "Tarih" veya "Sayı" aralıklarına göre yapılır. (Örn: 2023 satışları, 2024 satışları...)

### LIST (Liste) Bölümlendirmesi
Belirli bir listeye ait spesifik değerlere göre gruplama yapar. (Örn: `durum` kolonu 'Aktif' olanlar bir bölüme, 'Pasif' olanlar bir bölüme veya `sehir` kolonu 'İstanbul', 'Ankara' olanlar gibi).

### HASH (Karma) Bölümlendirmesi
Verileri belirli bir hash fonksiyonuna ve belirlenen modülüs (parça sayısı) değerine göre rastgele ancak dengeli bir şekilde dağıtır. Verilerin tüm parçalara eşit dağıtılmasını istediğiniz durumlarda (Load Balancing) kullanılır.

---

## 3. Örnek: Range Partitioning Uygulaması

Logları veya ölçüm verilerini (Örn: IOT Cihaz verileri) aylık parçalara bölelim.

**1. Ana Tablonun Oluşturulması (Partitioned Table):**
Tabloyu oluştururken `PARTITION BY` anahtar kelimesi ile bölümlendirme stratejisini belirliyoruz. Ana tablo veri saklamaz, ancak `INSERT` ona yapılır; PostgreSQL her satırı otomatik olarak doğru bölüme yönlendirir.

```sql
CREATE TABLE olcumler (
    cihaz_id        int not null,
    log_tarihi      date not null,
    sicaklik        int,
    nem_orani       int
) PARTITION BY RANGE (log_tarihi);
```

**2. Alt Bölümlerin (Partitions) Oluşturulması:**
Ocak ve Şubat ayları için iki alt tablo oluşturalım.

```sql
-- Ocak 2024 Bölümü
CREATE TABLE olcumler_y2024m01 PARTITION OF olcumler
    FOR VALUES FROM ('2024-01-01') TO ('2024-02-01');

-- Şubat 2024 Bölümü
CREATE TABLE olcumler_y2024m02 PARTITION OF olcumler
    FOR VALUES FROM ('2024-02-01') TO ('2024-03-01');

-- Hiçbir bölüme uymayan satırların hata vermemesi için Default (Varsayılan) Bölüm
CREATE TABLE olcumler_default PARTITION OF olcumler DEFAULT;
```

> [!WARNING]
> `DEFAULT` bölümü acil durum içindir. Orada Mart satırları birikmişse Mart bölümünü eklemek **hata verir**; ayrıca her yeni bölümde `DEFAULT` taranır ve bu sırada kilitlenir. Bölümleri önceden oluşturun ve `DEFAULT`'un boş kaldığını izleyin.

**3. İndekslerin Oluşturulması:**
PostgreSQL 11'den itibaren indeksi ana tabloda bir kez tanımlamak yeterlidir. Mevcut tüm bölümlerde ve sonradan eklenenlerde otomatik oluşturulur.

```sql
CREATE INDEX idx_olcumler_tarih ON olcumler (log_tarihi);
```

`CREATE INDEX CONCURRENTLY` bölümlenmiş ana tabloda çalışmaz. Canlı sistemde yazmaları engellememek için indeksi parça parça kurun:

```sql
CREATE INDEX idx_olcumler_cihaz ON ONLY olcumler (cihaz_id);          -- Şimdilik INVALID
CREATE INDEX CONCURRENTLY idx_m01_cihaz ON olcumler_y2024m01 (cihaz_id);
ALTER INDEX idx_olcumler_cihaz ATTACH PARTITION idx_m01_cihaz;
-- Son iki adımı DEFAULT dahil her bölüm için tekrarlayın; hepsi bağlanınca ana indeks geçerli olur
```

> [!CAUTION]
> Eğer bir tablo bölümlendirilmişse (Partitioned) ve bir Primary Key (Birincil Anahtar) veya Unique kısıtlama eklemek isterseniz, bu kısıtlamanın (Index'in) içinde **Bölümleme Anahtarı (Partition Key)** kesinlikle yer almak zorundadır! (Yukarıdaki örnekte `log_tarihi` kolonu `cihaz_id` ile birlikte PK olmalıdır).

---

## 4. Bölüm Yönetimi (Ekleme ve Çıkarma)

Eski (Ocak 2024) verilerini tamamen sistemden uçurmak:
```sql
DROP TABLE olcumler_y2024m01; 
-- Milyonlarca satır saniyeler içinde silinir.
```

Eski veriyi ana tablodan ayırıp yedek olarak kenarda bekletmek:
```sql
SET lock_timeout = '2s';   -- Kısa süreli tam kilit alır; alamazsa vazgeç, tekrar dene
ALTER TABLE olcumler DETACH PARTITION olcumler_y2024m01;
-- PG 14+: sona CONCURRENTLY eklenirse ana tablo kilitlenmez. Ancak DEFAULT bölümü olan
-- tabloda (bu örnek gibi) ve transaction bloğu içinde çalışmaz.
-- Artık "olcumler" tablosuna SELECT attığınızda bu veri gelmez. Ama bağımsız bir tablo olarak kenarda durur.
```

Hazır doldurulmuş bir tabloyu bölüm olarak eklemek (önce `CHECK` eklenirse tablo kilitliyken taranmaz):
```sql
CREATE TABLE olcumler_y2024m03 (LIKE olcumler INCLUDING ALL);
-- ... veriyi yükleyin ...
ALTER TABLE olcumler_y2024m03 ADD CONSTRAINT mart_ck
    CHECK (log_tarihi >= '2024-03-01' AND log_tarihi < '2024-04-01');
ALTER TABLE olcumler ATTACH PARTITION olcumler_y2024m03
    FOR VALUES FROM ('2024-03-01') TO ('2024-04-01');
ALTER TABLE olcumler_y2024m03 DROP CONSTRAINT mart_ck;
```

---

## 5. Otomasyon: `pg_partman`

PostgreSQL yeni bölümleri kendiliğinden **oluşturmaz**. `pg_partman` eklentisi önceden bölüm açar ve eskileri kaldırır. `create_parent` komutunu **henüz bölümü olmayan** ana tabloda çalıştırın; bölümleri ve `DEFAULT` bölümünü kendisi oluşturur:

```sql
CREATE SCHEMA partman;
CREATE EXTENSION pg_partman SCHEMA partman;

SELECT partman.create_parent(
    p_parent_table := 'public.olcumler',
    p_control      := 'log_tarihi',
    p_interval     := '1 month',
    p_premake      := 4            -- 4 ay ilerisini hazırla
);

-- 12 aydan eski bölümleri ayır, tabloyu sakla
UPDATE partman.part_config
SET retention = '12 months', retention_keep_table = true
WHERE parent_table = 'public.olcumler';

-- Her gün çalıştırın (pg_cron veya pg_partman_bgw)
CALL partman.run_maintenance_proc();
```

---

## 6. Dikkat Edilecekler

- **Bölüm sayısı:** Binlerce bölüm planlama süresini ve belleği artırır. Aylık yetiyorsa günlük bölmeyin.
- **Filtre:** Sorguda bölümleme anahtarı yoksa tüm bölümler taranır ve sorgu yavaşlayabilir.
- **Kilit sayısı:** Her bölüm ve indeksi ayrı kilit tutar. `out of shared memory` alırsanız `max_locks_per_transaction` değerini artırın.
