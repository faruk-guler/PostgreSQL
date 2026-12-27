# Temel İşlemler ve psql Ustalığı

> **Bölüm Kapsamı:** Komut Satırından Veritabanı Yönetimi ve Yetkilendirme

---

## 1. psql Mastery (Komut Satırı Sanatı)

`psql`, SQL komutlarını çalıştırmanın yanı sıra "Meta-Komutlar" (backslash `\` ile başlayanlar) sunar.

### En Sık Kullanılan Meta-Komutlar

| Komut | Açıklama |
| :--- | :--- |
| `\l` | List Databases (Veritabanlarını listele) |
| `\c db_name` | Connect (Başka bir veritabanına bağlan) |
| `\dt+` | List Tables (Sadece tabloları detaylı göster - boyut dahil) |
| `\du` | List Users (Kullanıcıları ve yetkilerini listele) |
| `\dn` | List Schemas (Şemaları listele) |
| `\d table_name` | Describe (Tablo yapısını, indexleri göster) |
| `\x auto` | Expanded Display (Çıktı ekrana sığmazsa dikey moda geçer - Çok yararlı!) |
| `\timing on` | Sorgu süresini göster (Performance tuning için şart) |
| `\q` | Quit (Çıkış) |

### Trick: .pgpass Dosyası (Şifresiz Giriş)

Otomasyon scriptlerinde veya hızlı girişte şifre sormasını engellemek için `home` dizininde `.pgpass` dosyası oluşturulur.

**Format:** `hostname:port:database:username:password`

```bash
# Dosya oluştur (Linux)
echo "localhost:5432:*:postgres:gizliSifre" >> ~/.pgpass   # >> ekler, > var olanları siler
chmod 600 ~/.pgpass

# Artık şifre sormaz (-h, dosyadaki hostname ile eşleşmeli):
psql -h localhost -U postgres
```

### Kurumsal Bağlantı Profilleri: pg_service.conf

Mikroservislerde veya çok sayıda ortama (Prod, Staging, Test) bağlanan DBA ekiplerinde bağlantı parametrelerini tek tek yazmak yerine **`pg_service.conf`** dosyası kullanılır:

```ini
# ~/.pg_service.conf veya sistem genelinde /etc/postgresql-common/pg_service.conf

[prod_db]
host=db-primary.prod.example.com
port=5432
dbname=ecommerce
user=dba_admin
sslmode=verify-full

[stage_db]
host=10.0.10.50
port=5432
dbname=ecommerce_stage
user=developer
```

```bash
# Parametre yazmadan servis adıyla anında bağlanın:
psql service=prod_db

# Uygulama bağlantı dizgisi:
# "service=prod_db"
```

### İleri Düzey psql Hileleri ve Üretkenlik

| Meta-Komut / İpucu | Kullanım Amacı ve Pratik Örnek |
| :--- | :--- |
| **`\watch [saniye]`** | Sorguyu döngüsel olarak belirtilen saniyede bir çalıştırıp ekranı yeniler. Canlı kilit ve aktivite izleme için birebirdir:<br>`SELECT pid, state, query FROM pg_stat_activity WHERE state != 'idle' \watch 2` |
| **`\gexec`** | Bir SELECT sorgusunun ürettiği metin satırlarını doğrudan SQL komutu olarak yürütür. Toplu operasyonlar için sihirli bir araçtır:<br>`SELECT format('VACUUM ANALYZE %I.%I', schemaname, tablename) FROM pg_tables WHERE schemaname = 'public' \gexec` |
| **`\gset [önek]`** | Sorgu sonucunu psql oturum değişkenine atar:<br>`SELECT count(*) AS total FROM users \gset`<br>`\echo Toplam kullanıcı sayısı: :total` |
| **`\copy` vs `COPY`** | **`COPY`:** PostgreSQL sunucusunda çalışır, sunucunun yerel dosya sistemine yazar/okur; superuser veya `pg_read_server_files` / `pg_write_server_files` rolü gerekir.<br>**`\copy`:** psql istemcisinin çalıştığı makinedeki dosyayı STDIN/STDOUT akışı üzerinden sunucuya aktarır; superuser yetkisi gerekmez! |

### `~/.psqlrc` ile Terminali Güçlendirme

Kullanıcı ev dizinindeki `.psqlrc` dosyası ile psql terminalinizi renklendirip zenginleştirebilirsiniz:

```sql
-- ~/.psqlrc
\set PROMPT1 '%[%033[1;32m%]%n@%m:%[%033[1;34m%]%/%[%033[0m%]%# '
\set HISTSIZE 50000
\set COMP_KEYWORD_CASE upper
\x auto
\timing on
```

### `search_path` ve Şema Güvenlik Önlemleri

PostgreSQL'de bir tablo adı şemasız yazıldığında (`SELECT * FROM users`), sunucu bu nesneyi `search_path` parametresindeki sıraya göre arar:

```sql
SHOW search_path;
-- Varsayılan: "$user", public
```

> [!WARNING]
> **Güvenlik Riski (Search Path Hijacking):** Kötü niyetli bir kullanıcı `public` şemasına standart sistem fonksiyonlarıyla aynı ada sahip tuzak bir fonksiyon yerleştirebilir.
> - **PostgreSQL 15+ Güvenlik Güncellemesi:** PostgreSQL 15 ile birlikte `public` şemasındaki varsayılan `CREATE` yetkisi tüm kullanıcılardan geri alınmıştır (`REVOKE CREATE ON SCHEMA public FROM PUBLIC`). Bu yalnızca **yeni** oluşturulan veritabanlarında geçerlidir; eski sürümden yükseltilenlerde aynı komutu kendiniz çalıştırın.
> - Güvenlik gerektiren fonksiyonlarda (`SECURITY DEFINER`) mutlaka arama yolunu sabitleyin: `ALTER FUNCTION my_func() SET search_path = pg_catalog, app, pg_temp;`. `pg_temp` en sonda olmalı; yazılmazsa geçici tablolar ilk sırada aranır.

---

## 2. Roles & Privileges (Güvenlik Yönetimi)

PostgreSQL'de "User" ve "Group" kavramı yoktur, hepsi "Role"dür. `LOGIN` yetkisi olan role "User" denir.

### a. Rol Oluşturma Best Practice

Production ortamında asla uygulama bağlantısı için `postgres` (superuser) kullanmayın!

```sql
-- 1. Yetkisiz bir kullanıcı oluştur
CREATE ROLE app_user WITH LOGIN PASSWORD 'GüçlüBirŞifre';

-- 2. Yetkileri manuel ver (Permission Denied by Default)
-- Veritabanına bağlanabilsin
GRANT CONNECT ON DATABASE my_database TO app_user;

-- Şemayı kullanabilsin
GRANT USAGE ON SCHEMA public TO app_user;

-- Tablolarda işlem yapabilsin
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO app_user;

-- SERIAL kolonlu tablolara INSERT için sequence yetkisi (IDENTITY kolonlarda gerekmez)
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO app_user;
```

> [!TIP]
> Yalnızca okuyan veya yazan hesaplar için hazır roller vardır (PG 14+): `GRANT pg_read_all_data TO rapor_user;` tüm şemalardaki tablolara okuma yetkisi verir. `pg_write_all_data` yazma, `pg_monitor` izleme içindir.

### b. ALTER DEFAULT PRIVILEGES (Geleceği Yönetmek)

Bu komut PostgreSQL'de en çok unutulan ama en kritik güvenlik ayarıdır. Yukarıdaki `GRANT` komutları sadece **mevcut** tabloları etkiler. Yeni oluşturulacak tablolar için yetki devretmeniz gerekir.

```sql
-- "postgres" kullanıcısı tarafından oluşturulacak her yeni tablo için
-- "app_user"a otomatik yetki ver.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app_user;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
GRANT USAGE ON SEQUENCES TO app_user;
```

Bu ayar yalnızca `FOR ROLE` ile yazılan kullanıcının oluşturacağı nesneler için geçerlidir. Tabloları migrasyon kullanıcısı oluşturuyorsa onun adını yazın.

---

## 3. Logical Organization (Mantıksal Yapı)

PostgreSQL hiyerarşisi şöyledir:
**Instance (Cluster) -> Database -> Schema -> Table**

### Neden Schema (Şema) Kullanmalıyız?

MySQL'in aksine, PostgreSQL'de bir veritabanı içinde birden fazla "namespace" (alan adı) oluşturabilirsiniz. Buna Schema denir.

- **Kullanım Alanı 1 (Multi-Tenancy):** Aynı veritabanında `musteri_a` şeması ve `musteri_b` şeması oluşturup aynı tablo isimlerini (`users`, `orders`) çakışmadan kullanabilirsiniz.
- **Kullanım Alanı 2 (Organizasyon):** `public` şemasına her şeyi yığmak yerine, `app.users`, `log.audit`, `finance.invoices` gibi ayırabilirsiniz.

```sql
-- Şema oluştur
CREATE SCHEMA finance;

-- Tablo oluştur (Şema adıyla)
CREATE TABLE finance.invoices (
    id SERIAL PRIMARY KEY,
    amount NUMERIC(10, 2)
);

-- Hangi şemada olduğunuzu görün
SHOW search_path;

-- Varsayılan şemayı değiştir
SET search_path TO finance, public;
```

---

## 4. Bulk Data Loading (COPY Komutu)

Büyük miktarda veriyi PostgreSQL'e aktarmanın en hızlı yolu `COPY` komutudur. `INSERT` komutundan **10-100x daha hızlıdır**.

### CSV'den Veri Yükleme

```sql
-- Tablo oluştur
CREATE TABLE products (
    id INT,
    name TEXT,
    price NUMERIC
);

-- CSV dosyasından yükle
COPY products FROM '/tmp/products.csv' WITH (FORMAT csv, HEADER true);

-- Dosyada yalnızca bazı kolonlar varsa dosyadaki sırayla yazın (burada: name,price)
COPY products (name, price) FROM '/tmp/products_name_price.csv' CSV HEADER;
```

### PostgreSQL'den CSV'ye Aktarma

```sql
-- Tüm tabloyu CSV'ye aktar
COPY products TO '/tmp/export.csv' WITH (FORMAT csv, HEADER true);

-- Sorgu sonucunu CSV'ye aktar
COPY (SELECT * FROM products WHERE price > 100) TO '/tmp/expensive.csv' CSV HEADER;
```

### psql ile COPY (\copy)

Sunucu yerine **istemci** tarafındaki dosyayı kullanmak için `\copy` kullanın (backslash ile):

```bash
# psql içinde
\copy products FROM 'C:/data/products.csv' CSV HEADER
```

### Performans İpuçları

1. **Index'leri geçici olarak kaldırın:** Büyük yüklemeden önce index'leri drop edin, sonra yeniden oluşturun.
2. **UNLOGGED tablo kullanın:** Geçici yüklemeler için WAL yazmayı kapatın.

   ```sql
   CREATE UNLOGGED TABLE temp_load (...);
   ```

3. **maintenance_work_mem arttırın:** Index oluşturma hızlanır.

---

## 5. Monitoring & Maintenance (İzleme ve Bakım)

Bir DBA (Database Administrator) olarak gününüzün çoğu bu sorgularla geçer.

### a. Şu an kim ne yapıyor? (pg_stat_activity)

```sql
SELECT pid, usename, client_addr, state, query
FROM pg_stat_activity
WHERE state != 'idle';
```

*Bu sorgu, o anda çalışan veya kilitlenmiş sorguları gösterir.*

### b. Tablo Boyutu (Diskte kapladığı yer)

```sql
SELECT schemaname, relname, pg_size_pretty(pg_total_relation_size(relid)) as total_size
FROM pg_catalog.pg_statio_user_tables
ORDER BY pg_total_relation_size(relid) DESC
LIMIT 10;
```

### c. Kilitleme Sorunlarını Bulma (Blocking Locks)

Bazen bir işlem diğerini bekletir. Bunu bulmak için:

```sql
SELECT blocked.pid        AS blocked_pid,
       blocked.usename    AS blocked_user,
       blocked.query      AS blocked_query,
       blocking.pid       AS blocking_pid,
       blocking.usename   AS blocking_user,
       blocking.state     AS blocking_state,
       blocking.query     AS blocking_query
FROM pg_stat_activity AS blocked
CROSS JOIN LATERAL unnest(pg_blocking_pids(blocked.pid)) AS b(pid)
JOIN pg_stat_activity AS blocking ON blocking.pid = b.pid;
```

---

## 6. Connection Strings & Parameters

Uygulamanızın veritabanına nasıl bağlandığını bilmek, troubleshooting ve güvenlik için kritiktir.

### a. Standard Connection String (libpq Format)

PostgreSQL'in resmi C kütüphanesi (libpq) bu formatı kullanır. psycopg, pgx ve node-postgres bunu destekler; JDBC'nin kendi biçimi vardır (aşağıda).

```bash
postgresql://[user[:password]@][host][:port][/dbname][?param1=value1&...]

# Örnekler
postgresql://postgres:mypass@localhost:5432/mydb
postgresql://app_user@192.168.1.100/production
postgresql://user@/mydb  # Unix socket (port yok, lokal bağlantı)
postgresql://user@localhost/mydb?sslmode=require&application_name=web_app
```

### b. Key=Value Format

libpq aynı bilgileri bu biçimde de kabul eder:

```bash
host=localhost port=5432 dbname=mydb user=postgres password=secret sslmode=require
```

### c. JDBC URL

Java uygulamaları için:

```text
jdbc:postgresql://host:port/database?param=value

# Örnek
jdbc:postgresql://db.example.com:5432/mydb?sslmode=verify-full&sslrootcert=/etc/ssl/certs/ca.crt
```

İnternetteki örneklerde geçen `sslfactory=org.postgresql.ssl.NonValidatingFactory` sertifikayı doğrulamaz; araya girme saldırısına açıktır, yalnızca testte kullanın.

### d. Önemli Connection Parametreleri

| Parametre | Değerler | Açıklama | Önerilen Production Değeri |
| :---------- | :--------- | :--------- | :--------------------------- |
| `sslmode` | disable, allow, prefer, **require**, verify-ca, **verify-full** | SSL zorlama seviyesi | `require` veya `verify-full` |
| `application_name` | string | `pg_stat_activity`'de görünür, debugging için | Uygulama adı (örn: `web_backend`) |
| `connect_timeout` | seconds | Bağlantı timeout (varsayılan: sınırsız!) | `10` |
| `options` | `-c param=value` | Session-level parametreler | `-c statement_timeout=30s` |
| `sslrootcert` | path | CA sertifika dosyası (`verify-full` için gerekli) | `/etc/ssl/certs/ca.crt` |
| `sslcert` | path | Client sertifikası (Mutual TLS için) | `/app/certs/client.crt` |
| `sslkey` | path | Client private key | `/app/certs/client.key` |

### e. Production Connection String Örneği

```python
# Python (psycopg3)
import psycopg

conn = psycopg.connect(
    "postgresql://app_user@prod-db.example.com:5432/mydb"
    "?sslmode=verify-full"
    "&sslrootcert=/etc/ssl/certs/ca-certificates.crt"
    "&application_name=web_app_v2"
    "&connect_timeout=10"
    "&options=-c%20statement_timeout%3D60s"  # Boşluk ve = işareti kodlanmalı
)
```

```go
// Go (pgx)
connString := "postgres://app_user@prod-db:5432/mydb?sslmode=verify-full&application_name=api_server"
dbpool, err := pgxpool.New(context.Background(), connString)
```

### f. Environment Variables

Güvenlik için password'u connection string'den ayırın:

```bash
# .env file
export PGHOST=prod-db.example.com
export PGPORT=5432
export PGDATABASE=mydb
export PGUSER=app_user
export PGPASSWORD=secret123  # AMAN! Git'e eklemeyin!
export PGSSLMODE=require

# Uygulama sadece şunu yapar
psql  # Otomatik environment'tan alır
```

### g. Troubleshooting: Connection Refused

```bash
# 1. PostgreSQL çalışıyor mu?
systemctl status postgresql

# 2. Port dinliyor mu?
sudo ss -tlnp | grep 5432

# 3. Firewall açık mı?
sudo firewall-cmd --list-all  # RHEL/Rocky (--list-ports, servis ve rich rule izinlerini göstermez)
sudo ufw status  # Ubuntu

# 4. pg_hba.conf izin veriyor mu?
sudo -u postgres psql -c "SELECT line_number, type, database, user_name, address, auth_method, error FROM pg_hba_file_rules"

# 5. postgresql.conf listen ediyor mu?
grep listen_addresses /var/lib/pgsql/data/postgresql.conf
# Uzak bağlantı için: listen_addresses = '*'
```

> [!TIP]
> **Production'da `application_name` kullanın!** Aynı anda 100 bağlantı varken hangi uygulama/servis olduğunu anlamanız hayat kurtarır:
>
> ```sql
> SELECT application_name, count(*) 
> FROM pg_stat_activity 
> GROUP BY application_name;
> 
> -- Çıktı:
> -- web_backend        | 45
> -- api_server         | 30
> -- batch_processor    | 5
> ```
