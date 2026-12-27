# Veri Taşıma, Entegrasyon ve ETL Stratejileri

> **Bölüm Kapsamı:** MySQL, Oracle ve MSSQL'den PostgreSQL'e Geçiş, pgloader, ora2pg ve CDC Desenleri

---

## 1. MySQL'den PostgreSQL'e Geçiş

### Temel Farklar

| Özellik | MySQL | PostgreSQL |
| :-------- | :------ | :----------- |
| `AUTO_INCREMENT` | Destekleniyor | `SERIAL` veya `IDENTITY` kullan |
| Büyük/Küçük Harf | Case-insensitive (varsayılan) | Case-sensitive (`LOWER()` ile sarmalayın) |
| Limit Syntax | `LIMIT 10 OFFSET 20` veya `LIMIT 20, 10` | Yalnızca `LIMIT 10 OFFSET 20` |
| `ENUM` Tipi | Sütun bazında | Global tip olarak tanımlanır |
| Boolean | `TINYINT(1)` | Gerçek `BOOLEAN` tipi var |

### Migrasyon Araçları

#### a. pgLoader

Şemayı, veriyi, indeksleri ve sequence'leri tek komutla taşır. MySQL, MS SQL, SQLite ve CSV kaynaklarını destekler.

#### b. Foreign Data Wrapper (FDW) Yöntemi

MySQL'i PostgreSQL'den direkt sorgulamak için `mysql_fdw`.

```sql
CREATE EXTENSION mysql_fdw;

CREATE SERVER mysql_server
FOREIGN DATA WRAPPER mysql_fdw
OPTIONS (host '192.168.1.100', port '3306');

CREATE USER MAPPING FOR postgres
SERVER mysql_server
OPTIONS (username 'root', password 'pass');

IMPORT FOREIGN SCHEMA wordpress
FROM SERVER mysql_server
INTO public;

-- Artık MySQL tabloları PostgreSQL'de görünür. Veriyi INSERT-SELECT ile taşıyın.
INSERT INTO new_posts SELECT * FROM old_posts;
```

---

## 2. Oracle'dan PostgreSQL'e Geçiş

Oracle'dan PostgreSQL'e geçiş daha karmaşıktır çünkü Oracle çok fazla proprietary özelliğe sahiptir (PL/SQL paketleri, Sequence syntax vb.).

### ora2pg (Oracle to PostgreSQL Migrator)

```bash
# Kurulum
dnf install ora2pg

# Config dosyası oluştur
ora2pg --init_project myproject
cd myproject

# config/ora2pg.conf dosyasını düzenle
ORACLE_DSN      dbi:Oracle:host=192.168.1.100;sid=ORCL
ORACLE_USER     system
ORACLE_PWD      password
SCHEMA          HR
TYPE            TABLE,VIEW,SEQUENCE,PROCEDURE

# Schema export
ora2pg -c config/ora2pg.conf -t TABLE -o schema.sql

# Data export
ora2pg -c config/ora2pg.conf -t COPY -o data.sql

# PostgreSQL'e import
psql -U postgres -d newdb -f schema.sql
psql -U postgres -d newdb -f data.sql
```

### PL/SQL → PL/pgSQL Dönüşümü

Oracle'ın PL/SQL'i ile PostgreSQL'in PL/pgSQL'i benzer ama bazı farklar vardır:

| Oracle | PostgreSQL |
| :------- | :----------- |
| `SYSDATE` | `CURRENT_TIMESTAMP` |
| `NVL(a, b)` | `COALESCE(a, b)` |
| `DECODE()` | `CASE` ifadesi |
| Paketler (Packages) | Şemalar (Schemas) ile organize edin |

---

## 3. MSSQL'den PostgreSQL'e Geçiş

Microsoft SQL Server'dan geçişte dikkat edilmesi gereken noktalar:

### T-SQL vs PL/pgSQL

| MSSQL | PostgreSQL |
| :------ | :----------- |
| `IDENTITY(1,1)` | `SERIAL` veya `IDENTITY` |
| `GETDATE()` | `CURRENT_TIMESTAMP` |
| `TOP 10` | `LIMIT 10` |
| `[BracketedIdentifiers]` | `"DoubleQuoted"` |
| `@@ROWCOUNT` | `GET DIAGNOSTICS row_count = ROW_COUNT;` |

### SSIS Replacement (ETL)

MSSQL'deki SSIS (Integration Services) için PostgreSQL'de alternatifler:

- **Apache Airflow:** Modern, Python-based ETL orkestrasyon aracı.
- **Pentaho Data Integration (Kettle):** Açık kaynak ETL aracı.
- **pg_cron:** Basit zamanlı görevler için yeterli.

---

## 4. Data Validation (Migrasyon Sonrası Doğrulama)

Migrasyon tamamlandıktan sonra veri bütünlüğünü doğrulamak şarttır.

### Row Count Karşılaştırması

```sql
-- Kaynak (MySQL)
SELECT COUNT(*) FROM users;

-- Hedef (PostgreSQL)
SELECT COUNT(*) FROM users;
```

### Checksum ile Karşılaştırma

```sql
-- MySQL
SELECT MD5(CONCAT_WS(',', id, name, email)) AS hash FROM users ORDER BY id;

-- PostgreSQL
SELECT MD5(CONCAT_WS(',', id::TEXT, name, email)) AS hash FROM users ORDER BY id;

-- Hash'leri diffleyin (Python/Bash script ile)
```

### Foreign Key Bütünlük Kontrolü

```sql
-- Yetim kayıtları bul (Müşterisi bulunmayan siparişler)
SELECT o.* FROM orders o
LEFT JOIN customers c ON o.customer_id = c.id
WHERE o.customer_id IS NOT NULL AND c.id IS NULL;
```

---

## 5. ETL Patterns (Extract, Transform, Load)

### Pattern 1: Batch Processing (Toplu İşlem)

Büyük veri setlerini bellek tüketimini ve kilit sürelerini minimize etmek için küçük parçalar halinde taşıyın:

```sql
-- 100K kayıtlık parçalar halinde taşıma.
-- OFFSET yerine son id'den devam edilir: OFFSET büyüdükçe her parça yavaşlar.
DO $$
DECLARE
    v_son_id   BIGINT := 0;
    v_yeni_id  BIGINT;
BEGIN
    LOOP
        WITH paket AS (
            INSERT INTO new_table
            SELECT * FROM foreign_table
            WHERE id > v_son_id
            ORDER BY id
            LIMIT 100000
            RETURNING id
        )
        SELECT max(id) INTO v_yeni_id FROM paket;

        EXIT WHEN v_yeni_id IS NULL;
        v_son_id := v_yeni_id;
        COMMIT; -- Her parçadan sonra commit ederek kaynakları serbest bırak
    END LOOP;
END $$;
```

### Pattern 2: Zaman Damgasıyla Değişen Veriyi Çekme

Sadece değişen verileri taşımak için `updated_at` timestamp kullanın.

```sql
-- Son senkronizasyondan sonraki değişiklikler
SELECT * FROM source_table
WHERE updated_at > '2024-05-01 10:00:00';
```

> [!WARNING]
> Bu yöntem **silinen satırları göremez** ve o sırada henüz commit edilmemiş işlemleri kaçırabilir (birkaç dakika geriden başlayıp upsert ile üst üste bindirin). Silmeler de gerekiyorsa mantıksal replikasyon veya Debezium ile CDC kullanın.

### Pattern 3: Incremental Load

İlk seferde full yük, sonrasında sadece yeni kayıtları ekleyin (UPSERT).

```sql
INSERT INTO target_table (id, name, email)
SELECT id, name, email FROM source_table
ON CONFLICT (id) DO UPDATE
SET name = EXCLUDED.name, email = EXCLUDED.email;
```

---

## 6. Best Practices

1. **Test Ortamında Dene:** Production'a migrasyon yapmadan, tam bir copy üzerinde test edin.
2. **Kesintiyi Planlayın:** pgLoader ve ora2pg tek seferlik yükleme yapar; yükleme sırasında kaynağa yazma durdurulmalıdır. Kesintiyi kısaltmak için başka veritabanlarından CDC (Debezium vb.), PostgreSQL'den PostgreSQL'e ise mantıksal replikasyon kullanın.
3. **Performans Testi:** Migrasyon sonrası sorguları tekrar benchmark edin (`EXPLAIN ANALYZE`).
4. **İstatistikleri Güncelleyin:** `VACUUM ANALYZE` çalıştırın ki sorgu planlayıcı doğru kararlar versin.
