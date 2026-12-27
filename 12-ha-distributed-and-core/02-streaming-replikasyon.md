# Yüksek Erişilebilirlik (HA) ve Streaming Replikasyon

Üretim (Production) ortamlarında tek bir veritabanı sunucusuna (Master) bel bağlamak büyük bir risktir. Donanım arızası veya ağ kesintisi yaşandığında sisteminizin kapanmaması için en az bir adet yedek sunucu (Standby/Replica) bulundurulmalıdır.

PostgreSQL'de yüksek erişilebilirlik, **Streaming Replication (Akış Replikasyonu)** mimarisi üzerine kurulur. Bu özellik PostgreSQL 9.0 ile gelmiştir. Buna ek olarak:
- **9.1**: Synchronous replication
- **9.2**: Cascading replication
- **9.3**: Timeline switch following
- **9.4**: Replication slots ve gecikmeli standby (`recovery_min_apply_delay`)
- **12**: `recovery.conf` kaldırıldı; ayarlar `postgresql.conf` içine taşındı, `standby.signal` geldi
- **13**: `wal_keep_segments` yerine `wal_keep_size`

> [!NOTE]
> Bu bölümdeki komutlar **PostgreSQL 13 ve sonrası** içindir.

---

## 1. Streaming Replication Nasıl Çalışır?

PostgreSQL'de her `INSERT`, `UPDATE`, `DELETE` işlemi önce RAM'e, ardından diske **WAL (Write-Ahead Log)** adlı bir işlem günlüğü dosyasına yazılır. 

Streaming Replication mantığı basittir: Master sunucu üzerinde üretilen WAL dosyaları, anlık olarak ağ üzerinden Standby sunucuya gönderilir (Stream edilir). Standby sunucu bu logları alır ve sanki sorgular kendi üzerinde çalışmış gibi birebir aynı işlemleri (Replay) uygular.

*   **Master Sunucu (Primary):** Okuma ve Yazma (Read/Write) yapılabilen ana sunucudur.
*   **Standby Sunucu (Replica):** Sadece okuma (Read-Only) yapılabilen kopyadır (Hot Standby özelliği açıksa).

### Replikasyon Türleri
*   **Asynchronous (Asenkron) Replikasyon:** Master sorguyu çalıştırır, istemciye "Başarılı" döner, WAL dosyasını arkadan gönderir. Çok hızlıdır, ancak elektrik aniden kesilirse son saniyelerdeki veri henüz Standby'a gitmemiş olabilir.
*   **Synchronous (Senkron) Replikasyon:** Master işlemi yapar, Standby'a yollar ve Standby'dan "Bana ulaştı ve diske yazıldı" onayı gelene kadar istemciye cevap dönmez. Kesinlikle veri kaybı olmaz (Zero Data Loss), ama performansı bir miktar düşürür.

---

## 2. Master Sunucu Yapılandırması

### `postgresql.conf` Parametreleri

**WAL arşivleme yöntemi:**
```ini
wal_level = replica       # 9.6 ve sonrası (minimal, replica, logical)
max_wal_senders = 10      # Eşzamanlı replikasyon bağlantı sayısı
wal_keep_size = 4GB       # pg_wal dizininde tutulacak WAL miktarı (PG 13+)
archive_mode = on
archive_command = '/usr/pgsql-16/bin/rsyncwal.sh %p %f'
```

**Replication slot yöntemi:**
```ini
wal_level = replica            # Fiziksel slot için yeterli; mantıksal replikasyon da gerekiyorsa 'logical'
max_wal_senders = 5
max_replication_slots = 5
max_slot_wal_keep_size = 50GB  # Kopuk bir standby'ın diski doldurmasını önler (PG 13+)
```

### Parametrelerin Açıklamaları

**`wal_level`**: WAL içine ne kadar bilgi yazılacağını belirtir:
- `minimal`: Sadece crash recovery için gerekli bilgiler
- `replica`: PITR ve hot standby için gereken ek bilgiler (replikasyon için bu kullanılır)
- `logical`: Logical replication için (en fazla WAL üretir)

**`max_wal_senders`**: Standby sunuculardan eşzamanlı yapılabilecek replikasyon bağlantısı sayısı. Base backup bağlantıları da dahildir.

**`wal_keep_size`** (PG 13+, eski adı `wal_keep_segments`): `pg_wal` dizininde tutulacak en az WAL miktarı. Standby bundan daha fazla geride kalırsa master gerekli WAL'ları silebilir ve replikasyon durur.

**`archive_command`**: WAL dosyalarının nereye nasıl gönderileceğini belirler. Kullanılabilir makrolar:
- `%p`: Arşivlenecek WAL dosyasının tam yolu
- `%f`: Arşivlenecek dosyanın sadece adı

Örnek rsync scripti (`rsyncwal.sh`):
```bash
#!/bin/bash
set -euo pipefail
# Hata olursa script sıfırdan farklı kodla çıkar; PostgreSQL WAL'ı silmez ve tekrar dener
rsync -a -e ssh "$1" "postgres@192.168.1.10:/pgsql/walarchive/$2"
```

### Replikasyon Kullanıcısı ve pg_hba.conf

```sql
-- Replikasyon kullanıcısı oluştur
CREATE ROLE replicauser WITH REPLICATION LOGIN PASSWORD 'sifre';
```

`pg_hba.conf`'a standby sunucu için izin ekle:
```text
host replication replicauser 192.168.1.10/32 scram-sha-256
```

`wal_level`, `max_wal_senders` ve `archive_mode` değişiklikleri için PostgreSQL'i yeniden başlatın. Yalnızca `pg_hba.conf` değiştiyse `reload` yeterlidir.

**Replication slot oluştur:**
```sql
SELECT * FROM pg_create_physical_replication_slot('mgm_slot');
```

---

## 3. Standby Sunucu Kurulumu

### Parolasız SSH (WAL arşivlemesi için)

İki sunucuda da `postgres` kullanıcısı olarak:
```bash
ssh-keygen -t rsa
touch ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
# ~/.ssh/id_rsa.pub içeriğini diğer sunucunun authorized_keys dosyasına ekle
```

### pg_basebackup ile Base Backup (Önerilen Yöntem)

```bash
# WAL arşivleme yöntemi
pg_basebackup -D /var/lib/pgsql/16/data -c fast -X stream -P -Fp -R \
    -h 192.168.1.5 -p 5432 -U replicauser

# Replication slot yöntemi (-S: önceden oluşturulan slot'u kullanır)
pg_basebackup -D /var/lib/pgsql/16/data -c fast -X stream -S mgm_slot -P -Fp -R \
    -h 192.168.1.5 -p 5432 -U replicauser
```

**Parametreler:**
- `-c fast`: Checkpoint'i hızlı modda yap (ek yük oluşturur ama zaman kazandırır)
- `-X stream`: Yedek sırasında üretilen WAL'ı ayrı bir bağlantıdan akıtarak yedeğe ekle (varsayılan; eski `-x` seçeneği PG 10'da kaldırıldı)
- `-S mgm_slot`: Belirtilen replication slot'unu kullan
- `-P`: Yüzde ilerleme göster
- `-Fp`: "Plain" format (replikasyon için önerilen)
- `-R`: `standby.signal` dosyasını oluştur ve `primary_conninfo` (varsa `primary_slot_name`) ayarını `postgresql.auto.conf` içine yaz

### Standby `postgresql.conf` Ayarları

```ini
hot_standby = on              # Salt okunur sorguları kabul et
hot_standby_feedback = on     # Uzun sorgulardaki vacuum çakışmalarını önle
```

**Standby ayarları (PG 12+):** Sunucuyu standby yapan, veri dizinindeki boş `standby.signal` dosyasıdır (`-R` bunu oluşturur). Diğer ayarlar `postgresql.conf` veya `postgresql.auto.conf` içine yazılır.

Parolayı bu dosyalara yazmak yerine standby'da `postgres` kullanıcısının `~/.pgpass` dosyasına koyun (`chmod 600`):

```text
192.168.1.5:5432:replication:replicauser:sifre
```

WAL arşivleme yöntemi:
```ini
primary_conninfo = 'host=192.168.1.5 port=5432 user=replicauser'
restore_command = 'cp /pgsql/walarchive/%f %p'
archive_cleanup_command = 'pg_archivecleanup /pgsql/walarchive %r'
recovery_target_timeline = 'latest'
```

> [!CAUTION]
> `archive_cleanup_command`, standby'ın artık ihtiyaç duymadığı WAL'ları arşivden **siler**. Arşiv aynı zamanda PITR yedeği için kullanılıyorsa veya başka standby'lar da okuyorsa bu satırı **yazmayın**; temizliği yedekleme aracı (pgBackRest, Barman) yapsın.

Replication slot yöntemi:
```ini
primary_conninfo = 'host=192.168.1.5 port=5432 user=replicauser'
primary_slot_name = 'mgm_slot'
recovery_target_timeline = 'latest'
```

> [!WARNING]
> PG 12+ sürümlerde veri dizininde `recovery.conf` varsa sunucu **başlamaz**. `standby_mode` kaldırıldı. `trigger_file` önce `promote_trigger_file` oldu, PG 16'da tamamen kaldırıldı. Yükseltme (promote) için `SELECT pg_promote();` veya `pg_ctl promote` kullanın.

---

## 4. Cascading Replikasyon

Cascading replication, bir standby sunucudan başka bir standby sunucu oluşturmak anlamına gelir. Yük dağılımı için kullanışlıdır:

```
Master → Standby-1 → Standby-2
```

Standby-1 yapılandırması:
```ini
hot_standby = on          # Hem standby olacak
max_wal_senders = 10      # Hem de Standby-2 için WAL gönderecek
                          # Primary'deki değerden düşük olamaz, yoksa standby açılmaz
```

---

## 5. Synchronous Replikasyon

Master'daki bir transaction'ın `COMMIT` yanıtı, en az 1 standby WAL kaydını diske yazdığını onaylayana kadar bekletilir.

> [!WARNING]
> Synchronous replication'da en az 1 aktif standby olmak zorundadır. Yoksa master'daki yazma işlemleri `COMMIT` anında beklemeye girer (okumalar etkilenmez).

Yapılandırma:

Standby `postgresql.conf` / `postgresql.auto.conf`:
```ini
primary_conninfo = 'host=192.168.1.5 port=5432 user=replicauser application_name=sb1'
```

Master `postgresql.conf`:
```ini
synchronous_standby_names = 'sb1,sb2'
# veya tümünü kabul etmek için (yukarıdakinin yerine):
# synchronous_standby_names = '*'
```

`FIRST 1 (sb1, sb2)` listedeki öncelik sırasına uyar, `ANY 1 (sb1, sb2)` ise hangisi önce yanıt verirse onu yeterli sayar.

---

## 6. Replikasyon İzleme Parametreleri

**`wal_receiver_status_interval`**: Standby sunucunun üst sunucuya replikasyon durumu bildirdiği aralık (Öntanımlı: 10 saniye).

**`hot_standby_feedback`**: Standby'daki uzun sorgular hakkında master'a bilgi gönderir. Açıkken master vacuum'u bekletir (bloat artabilir). Raporlama amaçlı standby'larda önerilir.

**`wal_receiver_timeout`**: Replikasyon bağlantısının zaman aşımı süresi (Öntanımlı: 60 saniye). Master'ın çöküp çökmediğini anlamak için kullanılır.

---

## 7. Replikasyon Gecikmesini İzleme

```sql
-- Replikasyon gecikmesi (byte cinsinden)
-- Primary üzerinde. sent_lsn değil pg_current_wal_lsn() kullanın: henüz gönderilmemiş WAL da gecikmedir
SELECT application_name, client_addr,
    pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS byte_lag,
    replay_lag
FROM pg_stat_replication;
-- Replikasyon durumu
SELECT * FROM pg_stat_replication;

-- Standby üzerinde gecikmeyi kontrol et
-- Primary'de hiç yazma yoksa süre boş yere büyür; alınan her şey uygulandıysa 0 göster
SELECT CASE
         WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() THEN interval '0'
         ELSE now() - pg_last_xact_replay_timestamp()
       END AS replication_delay;
```

Son sorgu, bağlantı kopmuşsa da `0` gösterir. Bu yüzden `SELECT status FROM pg_stat_wal_receiver;` sonucunun `streaming` olduğunu ayrıca denetleyin.

---

## 8. Failover (Yük Devretme)

Master sunucu donanımsal olarak çökerse, Standby sunucuyu yeni Master ilan etme işlemine **Failover** denir.

**Önce eski Master'ın gerçekten kapalı olduğundan emin olun** (gücünü kesin veya ağdan ayırın). Hâlâ yazma alıyorsa iki Master oluşur.

Standby sunucudayken:
```sql
SELECT pg_promote();
```

> [!WARNING]
> Bir sunucu `pg_promote` ile Master yapıldıktan sonra, eski Master geri gelse bile kaldığı yerden Standby olarak çalışamaz. Eski sunucu ya `pg_rewind` ile yeni Master'a hizalanmalı ya da `pg_basebackup` ile baştan kopyalanmalıdır. (`pg_rewind` için `wal_log_hints = on` veya data checksums önceden açık olmalıdır.) Aksi takdirde **Split-Brain** (verilerin iki farklı Master'a ayrışması) yaşanır.
>
> Üretim ortamlarında Failover işlemleri genellikle **Patroni**, **repmgr** veya **Keepalived** gibi otomatik HA yazılımlarıyla yönetilir.
