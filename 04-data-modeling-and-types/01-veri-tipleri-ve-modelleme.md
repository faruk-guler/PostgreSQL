# Gelişmiş Veri Tipleri (Arrays, UUID, Range, JSONB)

> **Bölüm Kapsamı:** PostgreSQL'in Zengin Veri Tipleri: Diziler, UUIDv4/v7, Aralık Tipleri, Ağ Adresleri ve Collation

---

## 1. Arrays (Diziler)

PostgreSQL, sütunlarda dizi (array) saklamanıza izin verir. Bu özellik, ilişkisel modeli esnetir.

### Tanım ve Kullanım

```sql
CREATE TABLE products (
    id SERIAL PRIMARY KEY,
    name TEXT,
    tags TEXT[],                -- Metin dizisi
    prices NUMERIC[]            -- Sayı dizisi
);

-- Veri ekleme
INSERT INTO products (name, tags, prices) 
VALUES ('Laptop', ARRAY['elektronik', 'bilgisayar'], ARRAY[5000, 4800, 4500]);

-- veya süslü parantez ile:
INSERT INTO products (name, tags) 
VALUES ('Telefon', '{"elektronik", "mobil"}');
```

### Array Operatörleri

```sql
-- @> İçerir (Contains)
SELECT * FROM products WHERE tags @> ARRAY['elektronik'];

-- && Kesişim (Overlap)
SELECT * FROM products WHERE tags && ARRAY['mobil', 'tablet'];

-- unnest() - Diziyi satırlara dönüştür
SELECT id, name, unnest(tags) AS tag FROM products;

-- array_length()
SELECT name, array_length(prices, 1) AS price_count FROM products;
```

### GIN Index ile Hızlandırma

```sql
CREATE INDEX idx_tags ON products USING GIN (tags);
```

---

## 2. UUID (Universally Unique Identifier)

Dağıtık sistemlerde çakışmayan benzersiz ID üretmek için kullanılır.

### UUID Kullanımı

```sql
-- gen_random_uuid() PG 13+ ile çekirdektedir, eklenti gerekmez (rastgele, UUIDv4).
-- PG 18+ kullanıyorsanız bunun yerine DEFAULT uuidv7() yazın (zamana göre sıralı).
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email TEXT UNIQUE
);

INSERT INTO users (email) VALUES ('test@example.com');
-- id otomatik olarak: 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11' gibi bir değer alır.
```

### UUID vs SERIAL

| Özellik | SERIAL/BIGSERIAL | UUID |
| :--- | :--- | :--- |
| Boyut | 4/8 byte | 16 byte |
| Sıralı mı? | Evet (1, 2, 3...) | v4: Hayır (rastgele), v7: Evet (zamana göre) |
| Dağıtık uygun mu? | Hayır (Çakışır) | Evet |
| Index verimliliği | Mükemmel | İyi (v7 ile çok daha iyi) |

> [!TIP]
> Yeni tablolarda **UUIDv7** tercih edin: zamana göre sıralı olduğu için B-Tree indeksini v4 gibi dağıtmaz. PG 18+ sürümünde yerleşik `uuidv7()` vardır; daha eski sürümlerde değeri uygulama tarafında veya `pg_uuidv7` eklentisiyle üretin. `uuid_extract_timestamp()` v7 içindeki zamanı okur (PG 18+; PG 17'de yalnızca v1'i destekler). Yani v7, oluşturulma zamanını açığa vurur.

---

## 3. Range Types (Aralık Tipleri)

Aralıkları (başlangıç-bitiş) tek bir değer olarak saklar. Rezervasyon sistemleri için mükemmeldir.

### Yerleşik Range Türleri

- `int4range` - Integer aralığı
- `numrange` - Numeric aralığı
- `tsrange` - Timestamp aralığı (zaman dilimi yok)
- `tstzrange` - Timestamp aralığı (zaman dilimi ile)
- `daterange` - Date aralığı

### Range Types Kullanımı

```sql
CREATE TABLE reservations (
    id SERIAL PRIMARY KEY,
    room TEXT,
    booked_period daterange
);

INSERT INTO reservations (room, booked_period) 
VALUES ('101', '[2024-06-01, 2024-06-05)');  -- 1-4 Haziran (5 Haziran hariç)

-- Çakışma kontrolü (OVERLAPS &&)
SELECT * FROM reservations
WHERE booked_period && '[2024-06-03, 2024-06-07)';

-- Aralıkta mı? (@>)
SELECT * FROM reservations
WHERE booked_period @> '2024-06-02'::date;
```

### Exclusion Constraint (Çakışma Önleme)

```sql
-- TEXT/INT gibi skaler tiplerde "=" operatörünü GiST ile kullanmak için gereklidir
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Aynı oda için çakışan rezervasyonu engelle
ALTER TABLE reservations 
ADD CONSTRAINT no_overlap 
EXCLUDE USING gist (room WITH =, booked_period WITH &&);
```

**PG 18+ (`WITHOUT OVERLAPS`):** Aynı kural artık birincil anahtar olarak yazılabilir; yabancı anahtarda da `PERIOD` ile kullanılabilir (`btree_gist` yine gerekir):

```sql
CREATE TABLE room_bookings (
    room          TEXT,
    booked_period daterange,
    PRIMARY KEY (room, booked_period WITHOUT OVERLAPS)
);
```

---

### 3.1. Multiranges (PG 14+)

Bazen tek bir aralık yetmez (örneğin: "Öğle arası hariç" mesai saatleri). Eskiden bunu `array` ile yapardık, şimdi `multirange` var.

```sql
-- Toplantı odası: 1 Haziran'da 09:00-12:00 VE 13:00-17:00 müsait
-- (tsmultirange tarih + saat ister; yalnızca saat yazılamaz)
SELECT '{[2026-06-01 09:00, 2026-06-01 12:00), [2026-06-01 13:00, 2026-06-01 17:00)}'::tsmultirange;

-- Multirange Operatörleri
-- İçeriyor mu?
SELECT '{[2026-06-01 09:00, 2026-06-01 12:00), [2026-06-01 13:00, 2026-06-01 17:00)}'::tsmultirange
       @> '2026-06-01 10:00'::timestamp; -- True
SELECT '{[2026-06-01 09:00, 2026-06-01 12:00), [2026-06-01 13:00, 2026-06-01 17:00)}'::tsmultirange
       @> '2026-06-01 12:30'::timestamp; -- False

-- Birleştir (Union)
SELECT '{[2026-06-01 10:00, 2026-06-01 11:00)}'::tsmultirange
     + '{[2026-06-01 11:00, 2026-06-01 12:00)}'::tsmultirange;
-- Sonuç: {["2026-06-01 10:00:00","2026-06-01 12:00:00")} (Otomatik birleşti)
```

---

## 4. Interval (Zaman Aralığı)

Zaman farkını (süre) temsil eder.

```sql
-- Tanım
SELECT INTERVAL '2 hours 30 minutes';
SELECT INTERVAL '1 year 3 months';

-- Hesaplama
SELECT NOW() + INTERVAL '7 days' AS next_week;
SELECT NOW() - created_at AS account_age FROM users;

-- Aralık karşılaştırması
SELECT * FROM logs WHERE created_at > NOW() - INTERVAL '24 hours';
```

---

## 5. Network Types (IP Adresleri)

### inet ve cidr

```sql
CREATE TABLE servers (
    id SERIAL PRIMARY KEY,
    name TEXT,
    ip_address INET,         -- IP adresi (host)
    network CIDR             -- Ağ bloğu
);

INSERT INTO servers (name, ip_address, network) 
VALUES ('web1', '192.168.1.100', '192.168.1.0/24');

-- Ağ içinde mi?
SELECT * FROM servers WHERE ip_address << '192.168.0.0/16';

-- Operatörler
SELECT '192.168.1.5'::inet << '192.168.1.0/24'::cidr;  -- true (İçinde)
SELECT '10.0.0.1'::inet << '192.168.0.0/16'::cidr;     -- false
```

### macaddr

```sql
CREATE TABLE devices (
    id SERIAL,
    mac macaddr
);

INSERT INTO devices (mac) VALUES ('08:00:2b:01:02:03');
```

---

## 6. Composite Types (Özel Veri Tipi)

Kendi yapılandırılmış veri tipinizi tanımlayabilirsiniz.

```sql
-- Tip tanımla
CREATE TYPE address AS (
    street TEXT,
    city TEXT,
    postal_code TEXT
);

-- Tabloda kullan
CREATE TABLE customers (
    id SERIAL PRIMARY KEY,
    name TEXT,
    home_address address,
    work_address address
);

INSERT INTO customers (name, home_address, work_address) VALUES (
    'Ali Veli',
    ROW('Atatürk Cad. 123', 'İstanbul', '34000'),
    ROW('İş Merkezi', 'İstanbul', '34001')
);

-- Erişim
SELECT name, (home_address).city FROM customers;
```

---

## 7. ENUM (Sabit Değer Listesi)

Sınırlı seçenek listesi için kullanılır.

```sql
CREATE TYPE order_status AS ENUM ('pending', 'processing', 'shipped', 'delivered');

CREATE TABLE orders (
    id SERIAL PRIMARY KEY,
    status order_status DEFAULT 'pending'
);

INSERT INTO orders (status) VALUES ('processing');

-- Sadece tanımlı değerler kabul edilir
INSERT INTO orders (status) VALUES ('cancelled'); -- HATA!

-- Yeni değer ekleme
ALTER TYPE order_status ADD VALUE 'cancelled' AFTER 'delivered';
```

---

## 8. JSONB Hatırlatma (Karşılaştırma)

JSONB, Composite Type ve ENUM arasındaki farklar:

| Özellik | JSONB | Composite Type | ENUM |
| :-------- | :------ | :--------------- | :----- |
| Esneklik | Çok yüksek | Orta | Düşük |
| Şema zorunlu mu? | Hayır | Evet | Evet |
| Index desteği | GIN | Kısıtlı | B-Tree |
| Kullanım | Dinamik veri | Yapısal veri | Sabit listeler |

---

## 9. Generated Columns (Hesaplanmış Sütunlar)

PostgreSQL 12+ ile gelen bu özellik, bir sütunun değerinin diğer sütunlardan otomatik hesaplanmasını sağlar.

```sql
CREATE TABLE rectangles (
    width NUMERIC,
    height NUMERIC,
    -- Alan otomatik hesaplanır ve diskte saklanır (STORED)
    area NUMERIC GENERATED ALWAYS AS (width * height) STORED
);

INSERT INTO rectangles (width, height) VALUES (10, 20);
-- area sütunu otomatik olarak 200 olur.
-- area sütununa manuel INSERT yapamazsınız!
```

**Avantajı:** Trigger yazmaktan kurtarır ve indexlenebilir.

**PG 18+ (`VIRTUAL`):** Değer diskte tutulmaz, okurken hesaplanır. PG 18'den itibaren hiçbiri yazılmazsa varsayılan `VIRTUAL`'dır; bu yüzden tercihinizi açıkça yazın.

| | `STORED` | `VIRTUAL` (PG 18+) |
| :--- | :--- | :--- |
| Hesaplama | Yazarken | Okurken |
| Disk | Yer kaplar | Kaplamaz |
| İndeks | Oluşturulabilir | Oluşturulamaz |
| Var olan tabloya ekleme | Tabloyu yeniden yazar | Anında |

---

## 10. Collations & Locales (Dil ve Sıralama)

Metin verilerinin nasıl sıralanacağını (Sorting) ve karşılaştırılacağını (Comparison) belirler. Özellikle Türkçe ("i" vs "ı") gibi dillerde kritiktir.

### a. ICU vs Libc

PostgreSQL 15+ ile birlikte **ICU (International Components for Unicode)** collations standart hale gelmeye başladı. `libc` (işletim sistemi kütüphanesi) version upgrade'lerinde index bozulmalarına yol açabiliyordu.

### b. Case-Insensitive (Büyük/Küçük Harf Duyarsız) Sıralama

```sql
-- "Nondeterministic" collation oluştur (PG 12+)
CREATE COLLATION case_insensitive (
    PROVIDER = icu,
    LOCALE = 'und-u-ks-level2',
    DETERMINISTIC = false
);

CREATE TABLE users (
    username TEXT COLLATE case_insensitive UNIQUE
);

INSERT INTO users VALUES ('Admin'), ('admin'); 
-- HATA! UNIQUE kısıtı 'Admin' ve 'admin' değerlerini aynı kabul eder.

-- Sorguda kullanım
SELECT * FROM users WHERE username = 'ADMIN';
-- 'Admin' text'ini bulur (LIKE veya ILIKE kullanmadan!)
```

### c. Türkçe Sıralama Sorunu

```sql
-- Varsayılan C collation'da:
-- I, i, Ş, ş sıralaması yanlıştır.

-- Doğru sıralama için:
SELECT * FROM names ORDER BY name COLLATE "tr-TR-x-icu";
```

> [!WARNING]
> **Collation Versioning:** İşletim sisteminizi güncellediğinizde `libc` versiyonu değişirse, B-Tree indexleriniz bozulabilir. PG 15+ bunu algılar ve uyarır. Çözüm: `REINDEX` veya `ICU` kullanmak.

---

## 11. İkili Veri Saklama Mimarisi: BYTEA vs Large Objects vs S3

Veritabanlarında resim, PDF, video ve sertifika gibi ikili (binary) dosyaların nasıl saklanacağı konusunda 3 temel mimari yaklaşım mevcuttur:

### a. Yöntem 1: `BYTEA` Veri Tipi (Tablo İçinde)

Ham ikili bayt dizileri doğrudan tablonun bir kolonu olarak saklanır.

- **Boyut Sınırı:** Teorik olarak 1 GB (Pratikte satır başına 10–20 MB'ı geçmemelidir).
- **TOAST:** 2 KB'ı aşan veriler otomatik olarak TOAST tablosuna taşınır ve sıkıştırılır.
- **Avantajı:** Kusursuz ACID bütünlüğü. Müşteri silindiğinde vesikalık fotoğrafı da tek bir transaction içinde silinir.
- **Dezavantajı:** Milyonlarca dosya biriktiğinde veritabanı boyutu devasa boyutlara ulaşır (`$PGDATA` şişer); `pg_dump` saatler sürer ve `shared_buffers` gereksiz yere binary sayfalarla kirlenir.

### b. Yöntem 2: Large Objects (`pg_largeobject`, `lo_*` API)

PostgreSQL'in 4 TB'a kadar devasa dosyaları yönetmek için sunduğu özel mekanizmadır. Dosyalar 2 KB'lık parçalar halinde, her veritabanının kendi `pg_largeobject` sistem kataloğunda saklanır. Tabloda ise sadece bu nesnenin kimliği (`OID`) tutulur.

```sql
-- 1. Dosyayı sunucuya Large Object olarak yükle (OID döner)
SELECT lo_import('/tmp/kurumsal_rapor.pdf');
-- Çıktı: 194821

-- 2. Tabloya OID'yi bağla
INSERT INTO documents (doc_name, lo_oid) VALUES ('2024 Yılı Raporu', 194821);

-- 3. Large Object'i dışarı aktar
SELECT lo_export(194821, '/tmp/rapor_kopya.pdf');

-- 4. Silme (DİKKAT: Tablodan satır silinince Large Object otomatik SİLİNMEZ!)
SELECT lo_unlink(194821);
```

> [!WARNING]
> **DBA Large Object Tuzağı:**
> 1. **Yedekleme:** `pg_dump` tüm veritabanını alırken Large Object'leri varsayılan olarak yedekler. Ancak `-t`, `-n` veya `--schema-only` ile kısmi yedek alındığında bunlar **dahil edilmez**; bu durumda `-b` (`--large-objects`, PG 15 ve öncesinde `--blobs`) eklenmelidir.
> 2. **Yetim Nesneler (Orphan Blobs):** Tablodan satırı silseniz bile `pg_largeobject` içindeki veri kalır. Bu artık dosyaları temizlemek için periyodik olarak `vacuumlo` aracı çalıştırılmalıdır.

### c. Yöntem 3: Harici Nesne Deposu (S3 / MinIO / Ceph) + Metadata (ÖNERİLEN)

Modern kurumsal mimarilerde en çok tercih edilen bulut standardıdır:
- Dosya S3 veya MinIO bucket'ına yüklenir.
- PostgreSQL tablosunda dosyanın yalnızca **S3 URI'si**, **SHA-256 hash'i**, **MIME tipi** ve **bayt boyutu** saklanır.
- **Kazanım:** Veritabanı hafif kalır, sadece ilişkisel metadata'yı yönetir; dosya trafiği veritabanı motoruna ve RAM'ine yük bindirmeden doğrudan CDN veya S3 üzerinden istemciye akar.

### Karşılaştırma Özeti

| Kriter | BYTEA | Large Objects (`lo`) | Harici Nesne Deposu (S3) |
| :--- | :--- | :--- | :--- |
| **Maksimum Dosya Boyutu** | 1 GB | 4 TB | Pratikte sınırsız (nesne başına üst sınır sağlayıcıya bağlı) |
| **Streaming (Parça Parça) Okuma** | Hayır (Tüm veri RAM'e gelir) | Evet (`lo_read` ile offset) | Evet (HTTP Range Requests) |
| **ACID ve Transaction Bütünlüğü** | Tam | Tam, ama satır silinince nesne silinmez | Uygulama mantığına bağlı |
| **Veritabanı Şişmesi (Bloat/Yedek)** | Yüksek risk | Yüksek risk | Sıfır etki (En temiz mimari) |
| **Önerilen Kullanım Alanı** | Küçük ikonlar, SSL anahtarları (<1 MB) | Klasik sistemler, GIS haritaları | PDF, video, fatura, kullanıcı yüklemeleri |

---

## 12. İleri Düzey Bütünlük Kısıtları (Constraints) ve Erteleme Mimarisi

İlişkisel veritabanlarında veri bütünlüğünü uygulama koduna bırakmak (ORM katmanı vb.) veri kirlenmesine yol açar. PostgreSQL, motor seviyesinde çok gelişmiş kısıtlar sunar:

### a. `DEFERRABLE INITIALLY DEFERRED` (Kısıt Kontrolünü Erteleme)

Standart bir `Foreign Key` veya `UNIQUE` kısıtı, satır eklendiği an kontrol edilir. Eğer iki tablo birbirine karşılıklı referans veriyorsa (Döngüsel Bağımlılık / Circular FK) veya toplu bir ETL veri yüklemesi yapılıyorsa satırlar eklenemez:

```sql
-- Kısıtı transaction bitimine (COMMIT anına) erteleyen tanım:
CREATE TABLE siparis_kalemleri (
    id BIGINT PRIMARY KEY,
    siparis_id BIGINT,
    tutar NUMERIC(10,2),
    CONSTRAINT fk_siparis 
        FOREIGN KEY (siparis_id) REFERENCES siparisler(id)
        DEFERRABLE INITIALLY DEFERRED
);
```
* **DBA Kazanımı:** Satır eklenirken foreign key anında kontrol edilmez. Transaction içinde tüm veriler yüklendikten sonra `COMMIT` anında topluca kontrol edilir. Böylece döngüsel işlemler kilitlenmeden tamamlanır.

---

### b. `UNIQUE NULLS NOT DISTINCT` (PostgreSQL 15+ Tekil NULL Çözümü)

SQL standardına göre `NULL != NULL` olduğu için, klasik bir `UNIQUE` kolonunda **birden fazla `NULL` değer bulunabilir**:

```sql
-- ❌ Eski Davranış:
CREATE TABLE abonelikler (
    id SERIAL PRIMARY KEY,
    vergi_no TEXT UNIQUE -- Birden fazla satır NULL olabilir!
);
```

PostgreSQL 15 ile gelen `NULLS NOT DISTINCT` sözdizimi, `NULL` değerlerin de tıpkı diğer veriler gibi tekil olmasını sağlar:

```sql
-- ✅ PostgreSQL 15+ İle Sadece 1 Adet NULL Değere İzin Ver:
CREATE TABLE abonelikler (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vergi_no TEXT UNIQUE NULLS NOT DISTINCT
);
-- Artık vergi_no'su NULL olan 2. satır eklenemez (Unique violation hatası verir).
```

---

### c. `CHECK` Kısıtları ve Veri Doğrulama

Uygulamanın mantıksız veri basmasını (örneğin negatif tutar, bitiş tarihinin başlangıçtan önce olması) veritabanı düzeyinde engeller:

```sql
CREATE TABLE sozlesmeler (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    baslangic_tarihi DATE NOT NULL,
    bitis_tarihi DATE NOT NULL,
    aylik_ucret NUMERIC(10,2) NOT NULL,
    CONSTRAINT chk_tarih_tutarliligi CHECK (bitis_tarihi >= baslangic_tarihi),
    CONSTRAINT chk_pozitif_ucret CHECK (aylik_ucret > 0)
);
```

---

## Best Practices

1. **Doğru Tipi Seçin:** Tarih için `DATE`, saat ve zaman dilimi için `TIMESTAMPTZ`, para için `NUMERIC(10,2)`, binary için küçük dosyalarda `BYTEA`, büyük dosyalarda S3 + URL tercih edin.
2. **SERIAL Yerine IDENTITY:** Yeni tablolarda `SERIAL` yerine `BIGINT GENERATED ALWAYS AS IDENTITY` tercih edin.
3. **Kısıtları DB Seviyesinde Tutun:** Negatif sayılar ve tutarsız tarihler için `CHECK`, tekil NULL ihtiyaçlarında `NULLS NOT DISTINCT` kullanın.
4. **Generated Columns:** Hesaplanabilir veriler için Application tarafı yerine veritabanı özelliğini (`STORED`) kullanın.
5. **ENUM dikkatli kullanın:** Değer eklemek kolaydır ama silmek zordur: yeni bir tip oluşturup kolonu ona dönüştürmek gerekir (`pg_enum`'a elle dokunmayın).
6. **UUID için v7 tercih edin:** İndex verimliliği için sıralı UUID'ler (v7) daha iyidir.
