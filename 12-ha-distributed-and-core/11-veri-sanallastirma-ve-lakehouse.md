# PostgreSQL Veri Sanallaştırma ve Lakehouse Mimarisi (FDW - Foreign Data Wrappers & S3 Parquet)

Modern kurumsal mimarilerde veriler tek bir merkezde durmaz; farklı PostgreSQL veritabanlarına, mikroservislere, CSV/log dosyalarına ve AWS S3 gibi nesne depolama (Object Storage) alanlarındaki Parquet/ORC veri göletlerine (Data Lakehouse) dağılmıştır. Tüm bu verileri klasik ETL süreçleriyle tek bir yerde toplamaya çalışmak maliyetli, yavaş ve verimsizdir.

PostgreSQL, **SQL/MED (Management of External Data)** standardını uygulayan **Foreign Data Wrapper (FDW)** mimarisi sayesinde harici sistemlerdeki verileri fiziksel olarak kopyalamadan, yerel bir tabloymuş gibi doğrudan sorgulayabilen güçlü bir **Veri Federasyon Merkezi (Query Hub)** olarak çalışır.

---

## 1. FDW Mimarisi ve Çalışma Prensibi

```text
                                [Uygulama İstemcisi]
                                         |
                                         v
                         [PostgreSQL Veri Federasyon Merkezi]
                                         |
         +-------------------------------+-------------------------------+
         |                               |                               |
         v                               v                               v
   postgres_fdw                      file_fdw                     parquet_s3_fdw
         |                               |                               |
         v                               v                               v
[Uzak PG Veritabanı]            [/var/log/app.csv]            [AWS S3 / Parquet Lake]
```

PostgreSQL sorgu planlayıcısı, bir dış tabloya (Foreign Table) istek geldiğinde ilgili FDW sürücüsünü çağırır. Veri uzaktaki kaynaktan sadece ihtiyaç duyulan bloklar halinde akıtılır.

---

## 2. AWS S3 ve Parquet Veri Göleti (Data Lakehouse) Entegrasyonu

Büyük veri mimarilerinde soğuk veriler (cold data) AWS S3 veya MinIO üzerinde sıkıştırılmış kolonsal **Apache Parquet** formatında saklanır. PostgreSQL; `parquet_s3_fdw` veya **DuckDB FDW** aracılığıyla bu dosyalara doğrudan SQL ile erişebilir:

```sql
-- duckdb_fdw örneği (üçüncü parti eklenti; ayrıca kurulmalıdır)
CREATE EXTENSION IF NOT EXISTS duckdb_fdw;

CREATE SERVER lakehouse_s3 FOREIGN DATA WRAPPER duckdb_fdw
OPTIONS (database ':memory:', s3_region 'eu-central-1');

CREATE USER MAPPING FOR CURRENT_USER SERVER lakehouse_s3
OPTIONS (s3_access_key_id 'ANAHTAR', s3_secret_access_key 'GIZLI_ANAHTAR');

CREATE FOREIGN TABLE s3_tarihsel_siparisler (
    siparis_id BIGINT,
    musteri_id BIGINT,
    tutar NUMERIC,
    siparis_tarihi DATE
) SERVER lakehouse_s3
OPTIONS (
    table 's3://kurumsal-veri-golu/siparisler_*.parquet'
);

-- PostgreSQL sıcak verisi ile S3 soğuk verisini UNION ALL ile birleştirme
SELECT id, musteri_id, tutar, tarih FROM siparisler -- Canlı OLTP Tablosu (Sıcak Veri)
UNION ALL
SELECT siparis_id, musteri_id, tutar, siparis_tarihi FROM s3_tarihsel_siparisler; -- S3 Parquet (Soğuk Veri)
```

> [!NOTE]
> Bu alan hızlı değişiyor. Kurmadan önce eklentinin PostgreSQL sürümünüzü desteklediğini doğrulayın; `pg_duckdb` de aynı iş için bir seçenektir. Yönetilen bulut servislerinde bu eklentiler çoğunlukla kurulamaz.

---

## 3. Güvenlik ve Ağ Best Practice'leri

1. **Bağlantı Şifreleme:** Dış sunucu tanımlarında `sslmode 'verify-full'` kullanın. `require` şifreler ama sunucunun kimliğini doğrulamaz.
2. **Kısıtlı Yetki:** `USER MAPPING` oluştururken uzak sunucuda asla `postgres` (superuser) hesabını kullanmayın; sadece ilgili tablolara salt okunur (`SELECT`) yetkisi olan servis hesapları tanımlayın.
3. **Zaman Aşımı Koruması:** Ağ kopmalarında yerel sorgunun asılı kalmaması için `postgres_fdw` sunucu tanımına `connect_timeout` ve `keepalives_idle` seçeneklerini ekleyin. Uzun süren sorguları kesmek için uzak sunucuda `statement_timeout` ayarlayın.
