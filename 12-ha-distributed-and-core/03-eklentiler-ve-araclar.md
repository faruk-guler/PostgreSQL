# Eklentiler ve Ekosistem Araçları

> **Bölüm Kapsamı:** TimescaleDB, Citus, pgvector ve pg_stat_statements

---

## 1. Specialty Extensions (Özel İş Yükleri)

PostgreSQL'i "her şeyi yapan veritabanı" haline getiren eklentilerdir.

### a. TimescaleDB (Zaman Serisi)

IoT, metrikler ve finansal veriler için optimize edilmiştir.

- **Hypertable:** Tabloları zamana göre otomatik böler (Partitioning).
- **Compression:** Benzer değerleri birlikte sıkıştırır; zaman serisinde diski çoğunlukla belirgin biçimde azaltır.
- **Continuous Aggregates:** Hızlı raporlama için ön hesaplama yapar.

### b. Citus (Dağıtık SQL)

Veritabanını birden fazla sunucuya (node) yayarak yatayda (scale-out) büyümenizi sağlar.

- **Distributed Tables:** Tabloları şarding yaparak nodelara dağıtır.
- **Parallel SQL:** Tüm CPU'ları aynı anda kullanır.

### c. pgvector (AI & Vector Search)

Yapay zeka (LLM) embeddinglerini saklamak ve benzerlik araması yapmak için kullanılır.

- **Veri Tipi:** `vector(1536)` (OpenAI embedding boyutu)
- **Index:** IVFFlat ve HNSW ile ultra hızlı cosine similarity araması.

```sql
CREATE EXTENSION vector;
CREATE TABLE items (embedding vector(3));
INSERT INTO items VALUES ('[1,2,3]'), ('[4,5,6]');
SELECT * FROM items ORDER BY embedding <-> '[3,1,2]' LIMIT 5;  -- <-> Öklid, <=> kosinüs uzaklığı

-- İndeksin operatör sınıfı, sorgudaki operatörle aynı olmalı
CREATE INDEX ON items USING hnsw (embedding vector_l2_ops);
```

---

## 2. Olmazsa Olmaz Eklenti: pg_stat_statements

Veritabanınızda ne olup bittiğini anlamak için **ZORUNLUDUR**. Her sorgunun istatistiğini (kaç kere çalıştı, ne kadar sürdü, kaç satır döndü) tutar.

### Aktifleştirme

```ini
# postgresql.conf
shared_preload_libraries = 'pg_stat_statements' # Restart gerekir
```

```sql
-- Veritabanında eklentiyi oluştur
CREATE EXTENSION pg_stat_statements;
```

### Toplamda En Çok Zaman Harcayan 5 Sorgu

```sql
SELECT 
    calls, -- Kaç kere çalıştı
    round(mean_exec_time::numeric, 2) AS avg_time_ms, -- Ortalama süre
    round(total_exec_time::numeric, 0) AS total_ms,   -- Toplam süre
    query -- Sorgu metni
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 5;
```
