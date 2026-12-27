# pgLoader ile Veritabanı Göçü ve Veri Aktarımı

`pgLoader`, PostgreSQL için geliştirilmiş yüksek performanslı bir veri kopyalama aracıdır. Sadece CSV okumakla kalmaz; **MS SQL Server, MySQL veya SQLite** gibi başka veritabanlarından PostgreSQL’e göç (migration) işlemleri için de yaygın olarak kullanılır.

## 1. Çalışma Modları ve Özellikleri

pgLoader temelde iki çalışma moduna sahiptir:
1. **Dosyadan Okuma:** CSV, sabit genişlikli metin ve DBF (dBase) gibi dosya formatlarını okuyarak hedef veritabanına `COPY` komutuyla (çok hızlı bir şekilde) yükleme yapar.
2. **Doğrudan Veritabanından Göç:** Kaynak ve hedef veritabanlarına aynı anda bağlanır. Kaynak veritabanının katalog tablolarına erişerek şemayı okur, aynı yapıyı (tablolar, indeksler, constraint'ler) PostgreSQL'de oluşturur ve verileri eşzamanlı olarak aktarır.

> [!WARNING]
> pgLoader **tek seferlik yükleme** yapar; yükleme sırasında kaynakta oluşan değişiklikleri izlemez. Kaynağa yazmayı durdurup yükleyin veya değişiklikleri CDC ile ayrıca taşıyın.

> [!TIP]
> pgLoader verileri bellekte okuyup anında transform edebilir. Hatalı kayıtları `reject.dat` ve `reject.log` dosyalarına ayırarak işlemin kesintiye uğramasını engeller.

---

## 2. Kurulum

pgLoader, Debian/Ubuntu veya RHEL sistemlerde paket yöneticileri ile kolayca kurulabilir:

```bash
# Debian / Ubuntu
sudo apt-get install pgloader  

# RHEL / Rocky Linux
sudo yum install pgloader
```

---

## 3. Komut Satırı Kullanımı (Basit Mod)

Hazırladığınız bir CSV dosyasını (`load.csv`) var olan `musteriler` tablosuna aktarmak için şu komut kullanılabilir:

```bash
pgloader --type csv \
  --field ad --field yas \
  --with "skip header = 1" \
  --with "fields terminated by ','" \
  load.csv "postgresql://kullanici:sifre@localhost/hedef_db?tablename=musteriler"
```

---

## 4. Yapılandırma Dosyası ile Gelişmiş Yükleme (.load)

Veri yükleme işlemi sırasında delimiter, encoding, header atlama veya memory limitleri gibi detayları yönetmek için bir `.load` konfigürasyon dosyası kullanılır.

**Örnek: `pgload_test.load` dosyası**
```sql
LOAD CSV
   FROM 'GeoLiteCity-Blocks.csv' WITH ENCODING iso-8859-1
        HAVING FIELDS (startIpNum, endIpNum, locId)
   INTO postgresql://user@localhost:54393/dbname
        TARGET TABLE geolite.blocks
        TARGET COLUMNS (
           iprange ip4r using (ip-range startIpNum endIpNum),
           locId
        )
   WITH truncate,
        skip header = 2,
        fields optionally enclosed by '"',
        fields escaped by backslash-quote,
        fields terminated by ','
   
   SET work_mem to '32 MB', maintenance_work_mem to '64 MB';
```

`ip4r` tipi ve `ip-range` dönüşümü için hedefte `ip4r` eklentisi kurulu olmalıdır. Dosya şu komutla çalıştırılır:
```bash
pgloader pgload_test.load
```

> [!NOTE]
> `WITH truncate` seçeneği, veri yüklenmeden önce hedef tablonun içeriğini temizler. `work_mem` ayarları ise aktarım sırasında PostgreSQL'e ne kadar bellek ayıracağınızı belirler. Daha fazla detay için [pgloader resmi dokümantasyonunu](https://pgloader.readthedocs.io/) inceleyebilirsiniz.

---

## 5. Veritabanından Veritabanına Göç Dosyaları

Bağlantı satırındaki parolada `@` geçiyorsa `@@`, `:` geçiyorsa `::` yazılır.

### MySQL (`mysql.load`)

```lisp
LOAD DATABASE
    FROM mysql://gocmen:gizliSifre@10.0.0.15:3306/ecommerce_db
    INTO postgresql://postgres:postgres@localhost:5432/ecommerce_db

WITH include drop, create tables, create indexes, reset sequences,
     workers = 4, concurrency = 1,
     batch rows = 25000, prefetch rows = 50000

SET PostgreSQL PARAMETERS
    work_mem to '128MB',
    maintenance_work_mem to '1GB'

CAST type datetime to timestamptz drop default drop not null using zero-dates-to-null,
     type date drop not null using zero-dates-to-null,
     type tinyint when (= 1 precision) to boolean drop typemod using tinyint-to-boolean,
     type year to integer;
```

`include drop`, hedefte aynı adlı tabloları **siler**. Yalnızca `tinyint(1)` kolonları boolean yapılır; diğer `tinyint` kolonlar sayıdır.

### MS SQL (`mssql.load`)

```lisp
LOAD DATABASE
    FROM mssql://sa:MssqlPass123!@10.0.0.20:1433/crm_database
    INTO postgresql://postgres:postgres@localhost:5432/crm_database

WITH include drop, create tables, create indexes, reset sequences

SET maintenance_work_mem to '1GB'

ALTER SCHEMA 'dbo' RENAME TO 'public';
```

### SQLite (`sqlite.load`)

```lisp
LOAD DATABASE
    FROM '/var/data/mobile_app.db'
    INTO postgresql://postgres:postgres@localhost:5432/mobile_app

WITH include drop, create tables, create indexes, reset sequences;
```

### Göçten Sonra

1. Satır sayılarını ve örnek özetleri karşılaştırın.
2. `VACUUM ANALYZE` çalıştırın.
3. Görünüm, prosedür ve tetikleyicileri elle taşıyın; pgLoader bunları çevirmez.
