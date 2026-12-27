# Yüksek Erişilebilirlik (High Availability) ve Replikasyon

> **Bölüm Kapsamı:** Replikasyona Genel Bakış, Patroni ile Otomatik Yük Devretme, HAProxy/PgBouncer Mimarisi ve HA Araçlarının Karşılaştırması

---

## 1. Temel: Replikasyon

Yüksek erişilebilirlik, verinin en az iki sunucuda bulunmasına dayanır:

- **Streaming (fiziksel) replikasyon:** Primary'nin tüm WAL'ı Standby'a akar. HA için kullanılan budur.
- **Mantıksal replikasyon:** Seçili tabloları kopyalar. Sürüm yükseltme ve veri aktarımı içindir, failover için değil.

---

## 2. Automatic Failover (Otomatik Geçiş)

**Kritik Bilgi:** PostgreSQL'in ("Core") kendisinde "Otomatik Failover" mekanizması YOKTUR. Eğer Primary çökerse, Standby kendiliğinden Primary olmaz. Bunu sizin tetiklemeniz (`pg_ctl promote`) gerekir.

Bu süreci otomatize etmek için harici araçlar kullanılır.

### a. Patroni (Endüstri Standardı)

Python ile yazılmış, modern ve en güvenilir HA çözümüdür.

- **Nasıl Çalışır:** Sunucuların durumunu "Distributed Key-Value Store" (etcd, Consul veya ZooKeeper) üzerinde tutar.
- **Leader Election:** Primary çökerse, Patroni instance'ları aralarında oylama yapar ve en güncel Standby'ı yeni Primary ilan eder.
- **Split-Brain Koruması:** Liderlik, DCS'te süresi dolan bir kilittir. Kilidini yenileyemeyen Primary kendini Standby'a düşürür. Eski Primary geri gelirse onu (gerekirse `pg_rewind` ile) Standby olarak ekler.

**Örnek `patroni.yml` (node1):**

```yaml
scope: prod-cluster
name: node1

restapi:
  listen: 0.0.0.0:8008
  connect_address: 10.0.0.11:8008

etcd3:
  hosts: 10.0.0.21:2379,10.0.0.22:2379,10.0.0.23:2379   # Tek sayıda, en az 3 düğüm

bootstrap:
  dcs:
    ttl: 30
    loop_wait: 10
    retry_timeout: 10
    maximum_lag_on_failover: 1048576   # 1 MB'tan geride olan standby lider olamaz
    postgresql:
      use_pg_rewind: true
      use_slots: true
      parameters:
        wal_level: replica
        max_connections: 200
  initdb:
    - encoding: UTF8
    - data-checksums                   # pg_rewind için gerekli (veya wal_log_hints)

postgresql:
  listen: 0.0.0.0:5432
  connect_address: 10.0.0.11:5432
  data_dir: /var/lib/pgsql/16/data
  bin_dir: /usr/pgsql-16/bin
  authentication:
    superuser:   { username: postgres,   password: "DEGISTIRIN" }
    replication: { username: replicator, password: "DEGISTIRIN" }
  parameters:
    ssl: "on"                          # Aşağıdaki hostssl satırları için gerekli
    ssl_cert_file: /etc/patroni/server.crt
    ssl_key_file: /etc/patroni/server.key   # Sahibi postgres, izni 0600
  pg_hba:
    - local all all peer
    - host all all 127.0.0.1/32 scram-sha-256   # Patroni'nin kendisi ve yerel PgBouncer
    - hostssl replication replicator 10.0.0.0/24 scram-sha-256
    - hostssl all all 10.0.0.0/24 scram-sha-256

watchdog:
  mode: automatic                      # Patroni donarsa sunucuyu yeniden başlatır
```

```bash
patronictl -c /etc/patroni/patroni.yml list         # Lider, gecikme, timeline
patronictl -c /etc/patroni/patroni.yml switchover   # Planlı geçiş
patronictl -c /etc/patroni/patroni.yml edit-config  # Küme geneli PostgreSQL ayarı
patronictl -c /etc/patroni/patroni.yml pause        # Bakım: otomatik failover'ı durdur
```

> [!IMPORTANT]
> PostgreSQL servisini `systemctl` ile değil Patroni üzerinden yönetin; `postgresql.service` devre dışı olmalıdır. Ortak ayarları `postgresql.conf` yerine `patronictl edit-config` ile değiştirin.

Varsayılan mod asenkrondur: failover'da son işlemler kaybolabilir. Kayıp kabul edilemiyorsa `synchronous_mode: true` ekleyin.

### b. HAProxy & PgBouncer

Uygulamanızın her failover işleminde IP adresi değiştirmesi zordur. Bunun yerine uygulama her zaman bir "Load Balancer"a (HAProxy) bağlanır.

- HAProxy, Patroni'nin API'sine sorarak "Şu an Primary kim?" diye öğrenir ve trafiği oraya yönlendirir.

```text
# haproxy.cfg (yazma portu; okuma için ayrı "listen" bloğunda GET /replica kullanın)
listen postgres_yazma
    bind *:5000
    option httpchk OPTIONS /primary
    http-check expect status 200
    default-server inter 3s fall 3 rise 2 on-marked-down shutdown-sessions
    server node1 10.0.0.11:6432 check port 8008
    server node2 10.0.0.12:6432 check port 8008
    server node3 10.0.0.13:6432 check port 8008
```

HAProxy'nin kendisi de tek nokta arızası olmasın: en az iki HAProxy kurup önüne Keepalived ile ortak IP koyun.

**Modern HA Mimarisi (Patroni + HAProxy + PgBouncer)**

```mermaid
graph TD
    App[Uygulama Sunucuları] -->|"Read/Write (Port 5000)"| HAProxy[HAProxy Load Balancer]
    App -->|"Read-Only (Port 5001)"| HAProxy
    
    HAProxy -->|Health Check| PatroniAPI(Patroni REST API)
    
    subgraph N1["Node 1 (Aktif)"]
        Patroni1[Patroni] -->|Yönetir| PG1[(PostgreSQL Primary)]
        PgBouncer1[PgBouncer] --> PG1
    end
    
    subgraph N2["Node 2 (Pasif)"]
        Patroni2[Patroni] -->|Yönetir| PG2[(PostgreSQL Standby)]
        PgBouncer2[PgBouncer] --> PG2
    end
    
    subgraph N3["Node 3 (Pasif)"]
        Patroni3[Patroni] -->|Yönetir| PG3[(PostgreSQL Standby)]
        PgBouncer3[PgBouncer] --> PG3
    end
    
    HAProxy -->|R/W Trafik| PgBouncer1
    HAProxy -.->|R/O Trafik| PgBouncer2
    HAProxy -.->|R/O Trafik| PgBouncer3
    
    PG1 ==>|Streaming Replication| PG2
    PG1 ==>|Streaming Replication| PG3
    
    etcd[(etcd Cluster)] -.->|DCS State| Patroni1
    etcd -.->|DCS State| Patroni2
    etcd -.->|DCS State| Patroni3
```

### c. Alternatif HA Araçları ve Mimari Karşılaştırma

PostgreSQL ekosisteminde Patroni dışında da yaygın kullanılan yüksek erişilebilirlik çözümleri bulunmaktadır. Projenin altyapı karmaşıklığına göre doğru aracı seçmek hayati önem taşır:

- **repmgr (Replication Manager):** 2ndQuadrant tarafından geliştirilen popüler bir replikasyon yönetim aracıdır. En büyük avantajı, harici bir dağıtık mutabakat deposuna (`etcd`, `Consul` vb.) ihtiyaç duymamasıdır; tüm küme durumunu PostgreSQL içindeki `repmgr` şemasında tutar. `repmgrd` arka plan servisi ile otomatik failover yapabilir. Ancak ağ kopmalarında Split-Brain'i engellemek için mutlaka bir **Witness Node (Şahit Düğüm)** ve çok dikkatli bir fencing mekanizması kurulmalıdır.
- **PgPool-II:** Veritabanı ile uygulama arasına giren bir proxy katmanıdır. Connection pooling ve yük dengelemenin (Read/Write splitting) yanı sıra dahili **Watchdog** servisi ile sanal IP (VIP) tabanlı failover sunar. Ancak SQL ayrıştırma (parse) ek yükü getirir ve karmaşık failover senaryolarında Patroni kadar sağlam bir konsensüs sunamaz.

#### HA Çözümleri Karşılaştırma Matrisi

| Kriter / Özellik | Patroni | repmgr | PgPool-II |
| :--- | :--- | :--- | :--- |
| **Konsensüs Mekanizması** | DCS (`etcd`, `Consul`, `K8s`) | Veritabanı İçi Tablo + Quorum | Watchdog Heartbeat / VIP |
| **Split-Brain Koruması** | Güçlü (DCS lider kilidi; watchdog ile en güvenlisi) | Dikkat gerektirir (Witness şart) | Eşik değerine bağlı (Split-brain riski var) |
| **Harici Bağımlılık** | Evet (etcd veya Consul kümesi) | Hayır (Tamamen yerel Postgres) | Hayır |
| **Konteyner / Cloud / K8s Uyumu** | Mükemmel (Endüstri Standardı) | Orta | Orta |
| **Yük Dengeleme (R/W Splitting)** | Harici (HAProxy / PgBouncer ile) | Harici (HAProxy ile) | Yerleşik (SQL düzeyinde analiz) |
| **Önerilen Kullanım Alanı** | Kurumsal, dinamik ve bulut sistemler | Ayrı bir DCS kümesi kurmak istemeyen klasik on-premise sunucular | Tek bir araçla hem havuzlama hem basit HA isteyen ortamlar |

---

## 3. Best Practices Özeti

1. **Patroni kullanın** - Manuel failover risklidir.
2. **Replication Slots kullanın** - Ama izleyin ve `max_slot_wal_keep_size` ile sınırlayın.
3. **Synchronous Replication** sadece kritik veriler için - Performans maliyeti yüksektir.
4. **HAProxy + PgBouncer** kombinasyonu ile uygulama tarafını basitleştirin.
5. **Test edin** - Failover senaryolarını production'a geçmeden önce mutlaka test edin.

> [!WARNING]
> Kendi yazdığınız Shell scriptleriyle otomatik failover yapmaya çalışmayın! "Split-Brain" (İki sunucunun da kendini Primary sanıp veri yazması) felaketine yol açabilir. Veri bütünlüğü için Patroni kullanın.
