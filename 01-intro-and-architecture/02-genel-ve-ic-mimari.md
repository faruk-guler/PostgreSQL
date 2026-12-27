# Genel Bakış ve İç Mimari

> **Bölüm Kapsamı:** Süreç, Bellek, Depolama Mimarisi, MVCC ve Sorgu Yaşam Döngüsü.

---

## PostgreSQL Mimarisi

Bu bölüm, PostgreSQL'in iç yapısını, nasıl çalıştığını ve bileşenlerinin birbiriyle nasıl etkileşime girdiğini derinlemesine inceler. Production ortamlarında performans sorunlarını çözmek ve doğru konfigürasyon yapmak için bu mimariyi anlamak kritiktir.

### 1. Process Architecture (Süreç Mimarisi)

PostgreSQL, **Process-based** (Süreç tabanlı) bir mimariye sahiptir. MySQL veya Oracle'ın bazı modlarında olduğu gibi "Thread-based" değildir.

```text
┌─────────────────────────────────────┐
│   İstemci (psql, pgAdmin, App)      │
└──────────────┬──────────────────────┘
               │ TCP/IP veya Unix Socket
┌──────────────▼──────────────────────┐
│   Postmaster (Ana Süreç)            │
│   - Bağlantı yönetimi               │
│   - Backend süreçleri oluşturur     │
└──────────────┬──────────────────────┘
               │
    ┌──────────┴──────────┬──────────┐
    ▼                     ▼          ▼
┌─────────┐         ┌─────────┐  ┌─────────┐
│Backend 1│         │Backend 2│  │Backend N│
│(Sorgu 1)│         │(Sorgu 2)│  │(Sorgu N)│
└────┬────┘         └────┬────┘  └────┬────┘
     │                   │            │
     └───────────┬───────┴────────────┘
                 ▼
    ┌────────────────────────────┐
    │   Shared Memory            │
    │   - Shared Buffers (Cache) │
    │   - WAL Buffers            │
    └────────────┬───────────────┘
                 ▼
    ┌────────────────────────────┐
    │   Disk (Veri Dosyaları)    │
    │   - Tables, Indexes        │
    │   - WAL (Write-Ahead Log)  │
    └────────────────────────────┘
```

#### a. Postmaster (Main Process)

- Veritabanı ilk başlatıldığında çalışan ana süreçtir (`postgres` binary'si)
- **Görevi:**
  - İstemcilerden gelen bağlantı isteklerini dinler (default port: 5432)
  - Her yeni bağlantı için yeni bir "Backend Process" fork eder
  - Arka plan süreçlerini başlatır ve yönetir
  - Shutdown veya crash durumunda recovery işlemlerini yönetir

#### b. Backend Processes (Client Connections)

- Her bir istemci bağlantısı, sunucuda kendine ait özel bir `postgres` süreci (PID) ile eşleşir
- Bu süreç, istemciden gelen SQL sorgularını alır, planlar, çalıştırır ve sonucu döndürür

> [!IMPORTANT]
> Her bağlantı bir işletim sistemi süreci olduğu için, çok yüksek sayıda (1000+) bağlantı CPU ve RAM üzerinde baskı yaratır. Production ortamlarında mutlaka **PgBouncer** gibi bir Connection Pooler kullanılmalıdır.

#### c. Background Processes (Arka Plan Süreçleri)

Sistemin sağlıklı çalışması için perde arkasında çalışan kritik süreçler:

1. **Background Writer (BgWriter):**
   - `Shared Buffers` üzerindeki "kirli" (değişmiş) sayfaları diske yazar
   - Checkpointer sürecinin yükünü hafifletir

2. **Checkpointer:**
   - Periyodik olarak tüm kirli sayfaları diske yazar
   - Crash durumunda kurtarma işleminin başlayacağı güvenli noktadır
   - WAL dosyalarının geri dönüştürülmesini sağlar

3. **Autovacuum Launcher:**
   - Tablolardaki "ölü" satırları temizler
   - İstatistikleri günceller (Query Planner için hayati)

4. **WAL Writer:**
   - WAL tamponundaki verileri diske (`pg_wal` dizinine) yazar
   - Veri bütünlüğünü sağlayan en kritik süreçtir

5. **Archiver (Opsiyonel):**
   - WAL dosyalarını yedekleme amacıyla başka bir konuma kopyalar
   - PITR (Point In Time Recovery) için gereklidir

> [!NOTE]
> `pg_stat_*` görünümlerini besleyen ayrı **Stats Collector** süreci PostgreSQL 15'te kaldırıldı. İstatistikler artık paylaşımlı bellekte tutulur.

### 2. Memory Architecture (Bellek Mimarisi)

PostgreSQL, belleği iki ana kategoride kullanır: **Shared Memory** (Paylaşımlı) ve **Local Memory** (Süreç Başına).

#### Shared Memory (Tüm Süreçler Tarafından Kullanılır)

1. **Shared Buffers:**
   - Veritabanı sayfalarının (8KB bloklar) RAM'de önbelleğe alındığı alandır
   - Disk I/O'yu azaltır (En önemli performans parametresi)
   - **Önerilen:** Toplam RAM'in %25'i (Örn: 64GB RAM → 16GB Shared Buffers)

2. **WAL Buffers:**
   - WAL kayıtlarının diske yazılmadan önce tutulduğu tampon
   - Varsayılan `-1`: `shared_buffers`'ın 1/32'si, en fazla bir WAL segmenti (16MB). Genellikle yeterlidir

3. **CLOG (Commit Log) Buffers:**
   - Transaction commit durumlarını tutar (MVCC için kritik)

#### Local Memory (Her Backend Süreci İçin Ayrı)

1. **work_mem:**
   - Sorting, hashing, join işlemleri için kullanılır
   - **Dikkat:** Her sorgu birden fazla `work_mem` alanı kullanabilir!
   - Örnek: 5 paralel sort → 5 × work_mem RAM kullanımı

2. **maintenance_work_mem:**
   - `VACUUM`, `CREATE INDEX`, `ALTER TABLE` gibi bakım işlemleri için
   - `work_mem`'den daha yüksek olabilir (Örn: 1-2GB)

3. **temp_buffers:**
   - Geçici tablolar için kullanılır

### 3. Storage Architecture (Depolama Mimarisi)

#### Veri Dizini Yapısı

```text
/var/lib/pgsql/16/data/
├── base/              # Veritabanı dosyaları (Her DB bir alt dizin)
├── global/            # Cluster-wide tablolar (pg_database)
├── pg_wal/            # WAL (Write-Ahead Log) dosyaları
├── pg_xact/           # Transaction commit durumları
├── pg_multixact/      # Multi-transaction durumları
├── pg_tblspc/         # Tablespace sembolik linkleri
├── postgresql.conf    # Ana konfigürasyon
└── pg_hba.conf        # Erişim kontrolü
```

#### WAL (Write-Ahead Logging)

PostgreSQL'in veri bütünlüğünü garanti eden mekanizma:

1. **Çalışma Prensibi:**
   - Sayfa Shared Buffers içinde değiştirilir ve değişikliğin WAL kaydı WAL tamponuna yazılır
   - `COMMIT` anında WAL diske yazılır (Sequential I/O - Hızlı)
   - Değişen veri sayfası daha sonra diske yazılır (Random I/O - Yavaş). Kural: bir sayfanın WAL'ı diske inmeden sayfanın kendisi yazılamaz

2. **Avantajları:**
   - Crash durumunda WAL'dan recovery yapılabilir
   - Streaming Replication için gereklidir
   - PITR (Point-in-Time Recovery) sağlar

#### TOAST (The Oversized-Attribute Storage Technique)

Büyük değerlerin (>2KB) saklanması için özel mekanizma:

- Büyük TEXT, JSONB, BYTEA değerleri otomatik olarak sıkıştırılır ve ayrı tabloda saklanır
- Ana tabloda sadece pointer (referans) tutulur
- Performans artışı sağlar

### 4. MVCC (Multi-Version Concurrency Control)

PostgreSQL'in eş zamanlı işlemleri yönetme mekanizması:

#### Nasıl Çalışır?

- Her satırın birden fazla versiyonu olabilir
- Her transaction kendi "snapshot"ını görür
- Okuma işlemleri yazma işlemlerini bloklamaz (ve tersi)

#### Tuple Header (Satır Başlığı)

Her satır şu bilgileri taşır:

- **xmin:** Bu satırı oluşturan transaction ID
- **xmax:** Bu satırı silen transaction ID (0 ise hala geçerli)
- **ctid:** Satırın fiziksel konumu (page + offset)

#### VACUUM'un Önemi

- MVCC nedeniyle eski satır versiyonları birikir ("bloat")
- `VACUUM` bu ölü satırları temizler
- `autovacuum` otomatik olarak çalışır (Mutlaka aktif olmalı!)

### 5. Query Processing (Sorgu İşleme)

Bir SQL sorgusunun yaşam döngüsü:

```text
1. Parser       → SQL'i parse tree'ye çevirir
2. Analyzer     → Tablo, kolon ve tipleri doğrular
3. Rewriter     → View'ları ve rule'ları uygular
4. Planner      → En düşük maliyetli planı seçer
5. Executor     → Plan'ı çalıştırır, sonuç döndürür
```

#### Query Planner

- Sorguyu çalıştırmanın farklı yollarını değerlendirir
- Maliyet tahminleri yapar (CPU, I/O, Memory)
- İstatistiklere dayanır (`ANALYZE` komutu ile güncellenir)

**Örnek Plan Tipleri:**

- **Sequential Scan:** Tüm tabloyu tarar
- **Index Scan:** Index kullanır
- **Bitmap Scan:** Birden fazla index birleştirir
- **Nested Loop:** İki tabloyu join eder

---

## Özet

PostgreSQL, **güçlü**, **esnek**, **ücretsiz** ve **güvenilir** bir veritabanıdır. Process-based mimarisi, MVCC mekanizması ve WAL sistemi sayesinde hem yüksek performans hem de veri güvenliği sağlar.

**Motto:** "The World's Most Advanced Open Source Relational Database" 🐘
