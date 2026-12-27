# PostgreSQL'e Giriş

> **Bölüm Kapsamı:** Dünyanın En Gelişmiş Açık Kaynak Veritabanı

---

## 1. PostgreSQL Nedir?

PostgreSQL (kısaca "Postgres"), nesne-ilişkisel (object-relational) bir veritabanı yönetim sistemidir (RDBMS). Açık kaynaklı, ACID uyumlu ve SQL standardına en yakın veritabanı sistemlerinden biridir.

### Temel Özellikler

- **Tamamen Açık Kaynak:** MIT benzeri PostgreSQL License (ticari kullanım serbest)
- **ACID Uyumlu:** Atomicity, Consistency, Isolation, Durability garantisi
- **Zengin Veri Tipleri:** JSON, Array, UUID, Range types, Geospatial (PostGIS)
- **Genişletilebilir:** Kendi veri tipinizi, fonksiyonunuzu, indexinizi yazabilirsiniz
- **Multi-Platform:** Linux, Windows, macOS, BSD

---

## 2. Tarihçe

| Yıl | Olay |
| :---- | :----- |
| **1986** | Berkeley Üniversitesi'nde POSTGRES projesi başlatıldı (Prof. Michael Stonebraker) |
| **1995** | Postgres95: SQL desteği eklendi |
| **1996** | İsim PostgreSQL oldu |
| **2005** | Windows desteği eklendi (v8.0) |
| **2010** | Streaming Replication (v9.0) |
| **2016** | Paralel sorgu (v9.6) |
| **2017** | Logical Replication, Declarative Partitioning (v10) |
| **2018** | JIT derleme, partition iyileştirmeleri (v11) |
| **2023** | SQL/JSON oluşturucuları (v16) |
| **2025** | Asenkron I/O, sanal üretilmiş kolonlar, `uuidv7()` (v18) |
| **2026** | `REPACK`, sequence replikasyonu, paralel autovacuum (v19) |

> **İlginç Bilgi:** PostgreSQL, 40 yıllık geçmişiyle sürekli gelişen nadir projelerden biridir.

---

### Hangi Sürümü Kullanmalı?

Her ana sürüm yaklaşık **5 yıl** desteklenir. Aralık 2026 itibarıyla durum:

| Sürüm | Destek sonu | Durum |
| :--- | :--- | :--- |
| 19 | Kasım 2031 | Güncel |
| 18 | Kasım 2030 | Destekleniyor |
| 17 | Kasım 2029 | Destekleniyor |
| 16 | Kasım 2028 | Destekleniyor |
| 15 | Kasım 2027 | Destekleniyor, yükseltmeyi planlayın |
| 14 | Kasım 2026 | **Destek bitti** |
| 13 | Kasım 2025 | **Destek bitti** |

Güncel liste: <https://www.postgresql.org/support/versioning/>

> [!NOTE]
> Bu dokümandaki yollar ve komutlar çoğunlukla `16` veya `18` ile yazılmıştır. Kendi sürüm numaranızla değiştirin.

#### Son Sürümlerde Öne Çıkanlar

| Sürüm | Yenilik |
| :--- | :--- |
| **17** | Artımlı yedek (`pg_basebackup --incremental`, `pg_combinebackup`), `JSON_TABLE`, mantıksal slot failover, `pg_createsubscriber` |
| **18** | Asenkron I/O (`io_method`), B-tree skip scan, `uuidv7()`, sanal üretilmiş kolonlar, `WITHOUT OVERLAPS`, OAuth, `pg_upgrade` ile taşınan istatistikler, varsayılan açık checksum |
| **19** | `REPACK (CONCURRENTLY)`, sequence'lerin mantıksal replikasyonu, paralel autovacuum, `ON CONFLICT DO SELECT`, pencere fonksiyonlarında `IGNORE NULLS`, JIT varsayılan olarak kapalı |

---

## 3. Neden PostgreSQL?

### a. Açık Kaynak vs Ticari

| Özellik | PostgreSQL | Oracle | MySQL (Enterprise) |
| :--- | :--- | :--- | :--- |
| Lisans Maliyeti | **$0** | Çekirdek başına ücretli | Sunucu başına abonelik |
| Vendor Lock-in | Yok | Var | Var (Oracle'a ait) |
| Community Desteği | Aktif | Ticari | Orta |
| Advanced Features | Full | Full | Kısıtlı |

### b. SQL Standardına Uyum

PostgreSQL, SQL:2023 Core uyumluluğu için zorunlu 177 özelliğin en az 170'ini destekler; standardın tamamına uyan bilinen bir veritabanı yoktur. Bu, kodunuzu başka veritabanlarına taşımanızı kolaylaştırır.

### c. Extensibility (Genişletilebilirlik)

Kendi veri tipinizi, operatörünüzü, aggregate'inizi ve indeks türünüzü ekleyebilirsiniz:

```sql
-- Kendi aggregate fonksiyonunuzu yazın
CREATE AGGREGATE my_avg (float8) (
    sfunc = float8_accum,
    stype = float8[],
    finalfunc = float8_avg,
    initcond = '{0,0,0}'  -- Bu olmazsa sonuç hep NULL döner
);

-- Eklentiyle yeni index türü ekleyin (örn: bloom filter)
CREATE EXTENSION bloom;
CREATE INDEX ON users USING bloom (email);
```

---

## 4. Kullanım Senaryoları

### a. Web Uygulamaları

- **Django, Ruby on Rails, Node.js:** Yaygın olarak PostgreSQL ile kullanılır (Django ve Rails'in kurulum varsayılanı SQLite'tır)
- JSON desteği sayesinde MongoDB benzeri esneklik + SQL gücü
- Örnek: Instagram, Spotify, Twitch

### b. Veri Ambarı (Data Warehousing)

- Paralel query desteği
- Partitioning ile çok büyük tabloların yönetimi
- OLAP workload'ları (Window Functions, CTEs)

### c. Coğrafi Bilgi Sistemleri (GIS)

- **PostGIS** eklentisi ile dünyanın en güçlü açık kaynak GIS veritabanı
- Örnek: OpenStreetMap

### d. Zaman Serisi Verileri

- **TimescaleDB** eklentisi ile IoT, metrikler, log verisi
- Örnek: Monitoring sistemleri, finans uygulamaları

---

## 5. PostgreSQL Ekosistemi

### Resmi Araçlar

- **psql:** Komut satırı istemcisi
- **pg_dump/pg_restore:** Yedekleme araçları
- **pgAdmin:** Web tabanlı GUI

### Popüler Eklentiler

- **PostGIS:** Coğrafi veri desteği
- **TimescaleDB:** Zaman serisi optimizasyonu
- **Citus:** Distributed SQL (yatay ölçekleme)
- **pg_stat_statements:** Query performans izleme
- **pgvector:** Vector search (AI/ML)

### Cloud Sağlayıcılar

- **AWS RDS/Aurora PostgreSQL**
- **Google Cloud SQL**
- **Azure Database for PostgreSQL**
- **Supabase** (Firebase alternatifi)

---

## 6. PostgreSQL vs Diğerleri

### PostgreSQL vs MySQL

| Özellik | PostgreSQL | MySQL |
| :-------- | :----------- | :------ |
| **ACID** | Tam destek | InnoDB'de var |
| **JSON** | JSONB (binary, doğrudan GIN ile indexlenebilir) | JSON (binary, generated column veya multi-valued index ile indexlenir) |
| **Window Functions** | Tam destek | v8.0+ |
| **CTE (WITH)** | Recursive destekli, yazma komutları da kullanılabilir | v8.0+ (recursive destekli) |
| **Partitioning** | Declarative (Range, List, Hash) | Declarative (Range, List, Hash, Key) |
| **Replication** | Fiziksel (senkron/asenkron) ve mantıksal | Binlog tabanlı; asenkron, yarı senkron, Group Replication |
| **Full Text Search** | Yerleşik (`tsvector`) | Yerleşik (InnoDB `FULLTEXT`) |
| **Lisans** | PostgreSQL (özgür) | GPL (Oracle'a ait) |

**Özet:** Karmaşık sorgular, veri bütünlüğü, genişletilebilirlik → **PostgreSQL**  
Basit CRUD, yüksek okuma trafiği → **MySQL**

### PostgreSQL vs MongoDB

PostgreSQL'deki **JSONB** tipi, MongoDB'nin tüm esnekliğini sağlar AMA SQL gücünü de verir:

```sql
-- MongoDB-style query, PostgreSQL'de
SELECT data->>'name' AS name
FROM users
WHERE data @> '{"city": "Istanbul"}';

-- Artı JOIN, Transaction, Foreign Key avantajları!
```

---

## 7. Kim Kullanıyor?

PostgreSQL'i kullandığını kendi mühendislik yazılarında anlatan kuruluşlardan bazıları: **Instagram**, **Reddit**, **Twitch**, **Notion**, **GitLab**. Uber ise 2016'da PostgreSQL'den MySQL'e geçişini yazmıştır; gerekçeleri (indeks yazma maliyeti, replikasyon) okumaya değerdir.

---

## 8. Başlangıç İçin Sonraki Adımlar

1. **Mimariyi Anlayın:** PostgreSQL'in Client-Server yapısını, bellek (Shared Buffers) ve arka plan süreçlerini (WAL Writer, Checkpointer, Autovacuum) kavrayın.
2. **Kurulum ve OS Optimizasyonunu Yapın:** Linux kernel parametrelerini (sysctl, HugePages, swappiness) prodüksiyon standartlarına göre ayarlayın.
3. **Temel İşlemleri Öğrenin:** `psql` istemcisi, meta-komutlar (`\d`, `\l`), roller, yetkiler ve şema hiyerarşisine hakim olun.
4. **Veri Modelleme ve SQL Ustalığı:** Zengin veri tipleri (JSONB, Range, UUID), analitik sorgular ve CTE desenleriyle verinizi doğru modelleyin.

---

## 9. PostgreSQL Felsefesi

PostgreSQL, sadece bir veritabanı değil, bir veri platformudur. Extensibility sayesinde:

- Machine Learning (pgvector, MADlib)
- Graph queries (Apache AGE)
- Time-series (TimescaleDB)
- Geospatial (PostGIS)

hepsini **tek bir veritabanında** yapabilirsiniz.
