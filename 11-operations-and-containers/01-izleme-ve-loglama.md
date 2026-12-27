# İzleme, Günlük Kayıtları ve Hata Tespiti (Monitoring & Logging)

**Prometheus + Grafana, Sistem Katalog Görünümleri (pg_stat_*), pgBadger ve Detaylı Log Yönetimi**

---

## 1. Prometheus + Grafana (Endüstri Standardı)

### postgres_exporter Kurulumu

`postgres_exporter`, PostgreSQL metriklerini Prometheus formatında sunan bir araçtır.

```bash
# RHEL/Rocky Linux 9 (güncel sürümü projenin "Releases" sayfasından alın)
wget https://github.com/prometheus-community/postgres_exporter/releases/download/v0.21.1/postgres_exporter-0.21.1.linux-amd64.tar.gz
tar -xvf postgres_exporter-0.21.1.linux-amd64.tar.gz
mv postgres_exporter-0.21.1.linux-amd64/postgres_exporter /usr/local/bin/

# Monitoring kullanıcısı oluştur
psql -U postgres -c "CREATE ROLE postgres_exporter WITH LOGIN PASSWORD 'password';"
psql -U postgres -c "GRANT pg_monitor TO postgres_exporter;"

# Parolayı yalnızca servis kullanıcısının okuyabileceği bir dosyaya yaz
install -d -m 750 -o root -g postgres /etc/postgres_exporter
printf '%s' 'password' > /etc/postgres_exporter/pass
chown postgres:postgres /etc/postgres_exporter/pass
chmod 600 /etc/postgres_exporter/pass
```

### systemd Servisi Olarak Çalıştırma

```ini
# /etc/systemd/system/postgres_exporter.service
[Unit]
Description=Prometheus PostgreSQL Exporter
After=network.target

[Service]
Type=simple
User=postgres
# 0.21 öncesi sürümler bu bayrakları tanımaz (DATA_SOURCE_URI ve DATA_SOURCE_PASS_FILE kullanır)
Environment="DATA_SOURCE_USER=postgres_exporter"
ExecStart=/usr/local/bin/postgres_exporter \
  --datasource.uri=localhost:5432/postgres?sslmode=disable \
  --datasource.pass-file=/etc/postgres_exporter/pass
Restart=always

[Install]
WantedBy=multi-user.target
```

`sslmode=disable` yalnızca exporter aynı sunucudaysa uygundur. Uzaktan bağlanıyorsa `sslmode=verify-full` kullanın. Metrikler `9187` portunda yayınlanır; bu portu yalnızca Prometheus sunucusuna açın.

```bash
systemctl daemon-reload
systemctl enable --now postgres_exporter
curl -s localhost:9187/metrics | grep '^pg_up'   # pg_up 1 olmalı
```

### Grafana Dashboard

postgres_exporter ile Prometheus entegre olduktan sonra, Grafana'da hazır bir dashboard import edin:

- Dashboard ID: **9628** (PostgreSQL Database)

---

## 2. pg_stat_* Views (System Catalog)

PostgreSQL'in kendi izleme araçları, `pg_stat_*` viewlarıdır.

### En Önemli View'lar

#### a. pg_stat_activity (Aktif Bağlantılar)

```sql
SELECT pid, usename, application_name, client_addr, state, 
       now() - query_start AS duration, query
FROM pg_stat_activity
WHERE state != 'idle'
ORDER BY duration DESC;
```

#### b. pg_stat_database (Veritabanı İstatistikleri)

```sql
SELECT datname, numbackends, 
       xact_commit, xact_rollback,
       blks_read, blks_hit,
       round(blks_hit::numeric / NULLIF(blks_hit + blks_read, 0) * 100, 2) AS cache_hit_ratio
FROM pg_stat_database
WHERE datname NOT IN ('template0', 'template1');
```

#### c. pg_stat_user_tables (Tablo İstatistikleri)

```sql
SELECT schemaname, relname, seq_scan, idx_scan, 
       n_tup_ins, n_tup_upd, n_tup_del,
       n_live_tup, n_dead_tup,
       last_vacuum, last_autovacuum
FROM pg_stat_user_tables
ORDER BY seq_scan DESC
LIMIT 10;
-- seq_scan yüksek olan tablolarda index eksikliği olabilir.
```

#### d. Statistics Collection & Configuration

PostgreSQL'in query planner'ı doğru kararlar verebilmek için (index kullansam mı, hash join mi yapsam?) istatistiklere muhtaçtır.

```ini
# postgresql.conf Ayarları
track_activities = on          # pg_stat_activity (Default: on)
track_counts = on              # pg_stat_user_tables (Autovacuum için kritik!)
track_io_timing = on           # I/O sürelerini ölçer (EXPLAIN ANALYZE için)
track_functions = all          # PL/pgSQL fonksiyon istatistikleri
track_wal_io_timing = on       # WAL yazma süreleri (PG 14+)
```

**Statistics Target (Örneklem Boyutu):**

Varsayılan hedef 100'dür: `ANALYZE` yaklaşık 30.000 satır örnekler. Dağılımı dengesiz büyük tablolarda bu yetmeyebilir.

```sql
-- Varsayılanı değiştir (Database geneli)
ALTER DATABASE mydb SET default_statistics_target = 200;  -- Varsayılan: 100

-- Tablo/Kolon bazlı (Daha yaygın)
-- Örn: 'status' kolonu çok dağılım gösteriyorsa
ALTER TABLE orders ALTER COLUMN status SET STATISTICS 1000;

-- Ayar sonrası mutlaka ANALYZE çalıştırın!
ANALYZE orders;
```

**Auto-Analyze Formülü:**

`ANALYZE` ne zaman otomatik çalışır?
`threshold + (scale_factor * table_size)`

Örn: 1 milyon satırlık tablo için (`threshold=50`, `scale_factor=0.1`):
`50 + (0.1 * 1,000,000) = 100,050` satır değiştiğinde analyze tetiklenir.

#### e. pg_stat_user_indexes (Index Kullanımı)

```sql
SELECT s.schemaname, s.relname, s.indexrelname, s.idx_scan
FROM pg_stat_user_indexes s
JOIN pg_index i ON i.indexrelid = s.indexrelid
WHERE s.idx_scan = 0 AND NOT i.indisunique -- PK ve UNIQUE indeksler kısıt görevi görür, silinmez
ORDER BY pg_relation_size(s.indexrelid) DESC;
-- Hiç kullanılmayan, diskte yer kaplayan indexler.
```

---

## 3. Logging Best Practices

### postgresql.conf Ayarları

```ini
# Log Destination
logging_collector = on
log_directory = 'log'
log_filename = 'postgresql-%a.log'  # Günlük rotasyon (Pazartesi, Salı vb.)
log_rotation_age = 1d
log_rotation_size = 0

# Ne loglanmalı?
log_min_duration_statement = 1000  # 1 saniyeden uzun sorgular loglanır
log_connections = on
log_disconnections = on
log_duration = off  # Her sorgunun süresini loglama (Çok gürültü yapar)
log_line_prefix = '%t [%p]: user=%u,db=%d,app=%a,client=%h ' # pgBadger bunu ek ayar olmadan okur
log_lock_waits = on  # Kilitleme sorunlarını logla (PG 19'da varsayılan açık)
log_checkpoints = on
log_temp_files = 0  # Geçici dosya kullanımını logla (work_mem yetersizliğini yakalar)
log_truncate_on_rotation = on  # Aynı ada sahip eski haftanın logunun üzerine temiz yaz

# Error Severity
log_min_messages = WARNING
log_min_error_statement = ERROR
```

### Log Satır Formatı (`log_line_prefix`) Referans Tablosu

PostgreSQL'de her log satırının başına eklenen bilgiler `log_line_prefix` kaçış sembolleriyle belirlenir:

| Sembol | Tanım ve Açıklama |
| :--- | :--- |
| **`%u`** | **User Name:** Veritabanına bağlanan kullanıcının adı. |
| **`%d`** | **Database Name:** Bağlanılan veritabanının adı. |
| **`%p`** | **Process ID:** İlgili backend sürecinin işletim sistemi PID numarası. |
| **`%m`** | **Timestamp with ms:** Milisaniye duyarlıklı tam zaman damgası (`2024-05-18 14:32:10.123 UTC`). |
| **`%t`** | **Timestamp without ms:** Milisaniyesiz zaman damgası. |
| **`%h`** | **Remote Host:** Bağlanan istemcinin IP adresi veya ana makine adı. |
| **`%r`** | **Remote Host & Port:** İstemci IP adresi ve port numarası (`192.168.1.50(54320)`). |
| **`%a`** | **Application Name:** İstemcinin ilettiği uygulama adı (`pgAdmin`, `DBeaver`, `my-app`). |
| **`%i`** | **Command Tag:** Yürütülen komut etiketi (`SELECT`, `idle in transaction`, `authentication`). |
| **`%e`** | **SQLSTATE Code:** 5 karakterli PostgreSQL hata kodu (`42P01` undefined table vb.). |
| **`%c`** | **Session ID:** Oturumu benzersiz tanımlayan onaltılık (hex) kimlik. |
| **`%l`** | **Session Line Number:** O oturum içinde üretilen log satırının sıra numarası. |
| **`%s`** | **Session Start Time:** Oturumun açıldığı başlangıç zamanı. |
| **`%v`** | **Virtual Transaction ID:** Sanal transaction ID (`1/234`). |
| **`%x`** | **Transaction ID:** Gerçek XID numarası (salt-okunur sorgularda `0` kalır). |
| **`%q`** | **Conditional Prefix:** Oturum olmayan süreçlerde (bgwriter, checkpointer) satır öneki burada biter; sonrası yalnızca istemci oturumlarında yazılır. |

### Denetim (Audit) Seviyeleri ve Kilit Bekleme Analizi

```ini
# postgresql.conf
log_statement = 'ddl'  # 'none', 'ddl', 'mod', 'all'
```

- **`none`:** SQL ifadeleri loglanmaz.
- **`ddl`:** Sadece veri yapısını değiştiren `CREATE`, `DROP`, `ALTER` komutları loglanır.
- **`mod`:** DDL'e ek olarak veri değiştiren `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `COPY` komutları da loglanır.
- **`all`:** `SELECT` dahil tüm SQL cümleleri loglanır (KVKK, BDDK ve SPK denetimleri için gerekmedikçe yoğun sistemlerde diski hızla doldurabilir).

#### Kilit Bekleme Logları (`log_lock_waits = on`)

Bir işlem `deadlock_timeout` (varsayılan: 1000 ms) süresinden daha uzun süre kilit beklerse loglara şu şekilde yansır:

```log
LOG: process 32603 still waiting for ShareLock on transaction 3284 after 1000.125 ms
STATEMENT: UPDATE account SET balance = balance - 100 WHERE id = 10;
LOG: process 32603 acquired ShareLock on transaction 3284 after 3450.210 ms
STATEMENT: UPDATE account SET balance = balance - 100 WHERE id = 10;
```
Bu loglar sayesinde hangi sürecin hangi satır veya tabloda kilitlenip beklediği milisaniye cinsinden tespit edilir.

### Log Analizi (pgBadger)

**pgBadger**, PostgreSQL log dosyalarını parse ederek zengin ve interaktif bir HTML raporu üretir.

```bash
sudo dnf install pgbadger     # Debian/Ubuntu: apt install pgbadger

# -p: postgresql.conf'taki log_line_prefix ile AYNI olmalı, yoksa satırlar okunamaz
pgbadger -f stderr -p '%t [%p]: user=%u,db=%d,app=%a,client=%h ' \
  -o /var/www/html/pgbadger/weekly_report.html \
  /var/lib/pgsql/16/data/log/postgresql-*.log

# Raporun içeriği:
# - En yavaş sorgular ve çalışma sıklıkları
# - Saat bazında sorgu/trafik dağılımı
# - Checkpoint sıklığı ve I/O yükü
# - Lock wait (kilit bekleme) süreleri ve kilitlenen nesneler
```

> [!CAUTION]
> Rapor, sorgu metinlerini ve içindeki verileri gösterir. Web dizinine koyuyorsanız erişimi parolayla sınırlayın.

### Windows Event Log Entegrasyonu

Eğer PostgreSQL'i Windows üzerinde çalıştırıyorsanız, logları Windows Olay Görüntüleyicisi'nde (Event Viewer) toplamak için:

1. Olay kaynağını kaydedin (Yönetici olarak CMD):

    ```cmd
    regsvr32 "C:\Program Files\PostgreSQL\16\lib\pgevent.dll"
    ```

2. `postgresql.conf` ayarını güncelleyin:

    ```ini
    log_destination = 'eventlog'
    event_source = 'PostgreSQL'
    ```

---

## 4. Alerting (Uyarı Kuralları)

Kuralları Prometheus değerlendirir, bildirimi (e-posta, Slack) Alertmanager gönderir. Kurallar `prometheus.yml` içine değil, ayrı bir dosyaya yazılır:

```yaml
# /etc/prometheus/prometheus.yml
rule_files:
  - /etc/prometheus/rules/postgresql.yml
alerting:
  alertmanagers:
    - static_configs:
        - targets: ['localhost:9093']
```

### Örnek Alert Kuralları

```yaml
# /etc/prometheus/rules/postgresql.yml
groups:
  - name: postgresql_alerts
    rules:
      - alert: PostgreSQLDown
        expr: pg_up == 0
        for: 1m
        labels:
          severity: critical
        annotations:
          summary: "PostgreSQL instance is down"
      
      - alert: HighConnectionUsage
        # numbackends veritabanı başına gelir; önce sunucu bazında toplanır
        expr: sum by (instance) (pg_stat_database_numbackends) / max by (instance) (pg_settings_max_connections) > 0.8
        for: 5m
        labels:
          severity: warning
        annotations:
          summary: "Connection usage is above 80%"
      
      - alert: ReplicationLag
        # Standby'daki exporter'dan gelir. Primary boştayken de büyüyebilir
        expr: pg_replication_lag_seconds > 10
        for: 2m
        labels:
          severity: critical
        annotations:
          summary: "Replication lag is above 10 seconds"

      - alert: Deadlocks
        expr: increase(pg_stat_database_deadlocks[10m]) > 0
        labels:
          severity: warning
        annotations:
          summary: "Deadlock detected in {{ $labels.datname }}"
```

```bash
promtool check rules /etc/prometheus/rules/postgresql.yml
```

---

## 5. Custom Metrics (Özel Metrikler)

Bazı durumlarda, iş mantığınıza özgü metrikler toplamanız gerekebilir.

`postgres_exporter`'ın `--extend.query-path` seçeneği **kullanımdan kaldırılıyor**; yeni kurulumda kullanmayın. Özel sorgular için `sql_exporter` uygundur:

```yaml
# /etc/sql_exporter/pg_custom.collector.yml
collector_name: pg_custom
metrics:
  - metric_name: pg_custom_pending_orders
    type: gauge
    help: 'Number of pending orders'
    values: [pending_orders]
    query: |
      SELECT COUNT(*) AS pending_orders FROM orders WHERE status = 'pending'
```

Bu dosyayı `sql_exporter.yml` içindeki `collector_files` ve `collectors` alanlarına ekleyin. Grafana'da `pg_custom_pending_orders` metriğini görürsünüz.

---

## 6. Cache Analysis (pg_buffercache)

`pg_buffercache` extension'ı, shared_buffers (RAM cache) içeriğini analiz etmenizi sağlar.

### Kurulum ve Kullanım

```sql
CREATE EXTENSION pg_buffercache;

-- Hangi tablolar RAM'de en çok yer kaplıyor?
SELECT 
    c.relname,
    COUNT(*) AS buffers,
    pg_size_pretty(COUNT(*) * 8192) AS cache_size
FROM pg_buffercache b
JOIN pg_class c ON b.relfilenode = pg_relation_filenode(c.oid)
WHERE b.reldatabase IN (0, (SELECT oid FROM pg_database WHERE datname = current_database()))
GROUP BY c.relname
ORDER BY buffers DESC
LIMIT 10;

-- Buffer kullanım dağılımı (usagecount: 0 = soğuk, 5 = çok sık erişilen)
SELECT usagecount, COUNT(*) AS buffers,
       COUNT(*) FILTER (WHERE isdirty) AS dirty
FROM pg_buffercache
GROUP BY usagecount
ORDER BY usagecount;

-- Cache hit ratio pg_buffercache'ten HESAPLANAMAZ; pg_stat_database kullanılır:
SELECT round(100.0 * blks_hit / NULLIF(blks_hit + blks_read, 0), 2) AS cache_hit_ratio
FROM pg_stat_database
WHERE datname = current_database();
```

### Ne Zaman Kullanılır?

- Shared_buffers boyutunu optimize etmek istediğinizde
- Hangi tabloların "hot" (sık erişilen) olduğunu görmek için
- Cache eviction sorunlarını tespit etmek için

---

## 7. Advanced pg_stat_activity Queries

### Uzun Süren Sorguları Bul ve Sonlandır

```sql
-- 5 dakikadan uzun süren sorguları listele
SELECT 
    pid,
    now() - query_start AS duration,
    usename,
    query
FROM pg_stat_activity
WHERE state = 'active'
  AND now() - query_start > interval '5 minutes'
ORDER BY duration DESC;

-- Belirli bir sorguyu sonlandır
SELECT pg_terminate_backend(12345); -- PID'yi buraya yazın
```

### Idle in Transaction Sorunları

```sql
-- "Idle in transaction" durumunda 10 dakikadan fazla bekleyen bağlantılar
SELECT 
    pid,
    usename,
    application_name,
    now() - state_change AS idle_duration,
    query
FROM pg_stat_activity
WHERE state = 'idle in transaction'
  AND now() - state_change > interval '10 minutes';

-- Bunları sonlandır (Dikkatli kullanın!)
SELECT pg_terminate_backend(pid)
FROM pg_stat_activity
WHERE state = 'idle in transaction'
  AND now() - state_change > interval '30 minutes';
```

### Bağlantı Sayısı Kontrolü

```sql
-- Kullanıcı bazında aktif bağlantı sayısı
SELECT 
    usename,
    COUNT(*) AS connection_count,
    MAX(now() - backend_start) AS oldest_connection
FROM pg_stat_activity
GROUP BY usename
ORDER BY connection_count DESC;
```
