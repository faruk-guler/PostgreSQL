# Mamonsu ile PostgreSQL İzleme ve Performans Yönetimi

**Mamonsu**, Postgres Professional tarafından geliştirilen, Zabbix tabanlı, yüksek performanslı bir PostgreSQL izleme (monitoring) ve metrik toplama aracıdır. Diğer ajanların (agent) aksine, PostgreSQL'in iç yapısına çok hakimdir ve sunucu performansını, I/O durumunu, bellek kullanımını detaylı olarak izler.

Ayrıca `tune` (ayarlama) ve `report` (raporlama) gibi ekstra yeteneklere sahiptir.

---

## 1. Mimari ve Kurulum

Mamonsu kendi başına veri toplayan aktif bir aracıdır ve bu verileri **Zabbix Server**'a aktarır. Varsayılan kurulumunda 200'e yakın parametreyi izler ve trend analizi yapmanıza imkan tanır. Başlıcaları:

- **Bellek ve Checkpoint:** Buffer cache hit ratio, checkpoint yazma ve senkronizasyon süreleri.
- **Şişkinlik (Bloat):** Tablo ve indekslerdeki ölü alan yüzdeleri.
- **Replikasyon:** Standby gecikmesi, WAL üretim hızı.
- **XID Wraparound:** En eski transaction yaşı.
- **Autovacuum ve Kilitler:** Worker sayısı ve kilit bekleme süreleri.

### Kurulum (RHEL / Debian)

Mamonsu 3.5 sürümü PostgreSQL 12-18 ve Zabbix 4.0-6.4 destekler; PostgreSQL 19 kullanıyorsanız önce [sürüm notlarına](https://github.com/postgrespro/mamonsu/releases) bakın.

Önce Postgres Professional deposunu ekleyin, sonra paketi kurun:

```bash
# Depoyu ekle (tüm dağıtımlarda aynı betik; root ile çalıştırmadan önce içeriğini okuyun)
wget https://repo.postgrespro.ru/mamonsu/mamonsu/keys/pgpro-repo-add.sh
less pgpro-repo-add.sh
chmod 700 pgpro-repo-add.sh
sudo ./pgpro-repo-add.sh

# RHEL / CentOS / Rocky
sudo yum install mamonsu

# Debian / Ubuntu
sudo apt-get update
sudo apt-get install mamonsu
```

Servisi, aşağıdaki 2. ve 3. bölümdeki ayarları yaptıktan sonra başlatın.

---

## 2. PostgreSQL ile Entegrasyon (Bootstrap)

Mamonsu'nun veritabanından sağlıklı veri toplayabilmesi için kendine ait bir rolü ve veritabanı olması gerekir.

**Veritabanı Hazırlığı** (superuser ile):

```sql
CREATE USER mamonsu WITH PASSWORD 'GucluParola';
CREATE DATABASE mamonsu OWNER mamonsu;
```

```bash
# İzleme fonksiyonlarını mamonsu veritabanına kurar
# -M: nesnelerin sahibi olacak ve veriyi toplayacak yetkisiz kullanıcı
# -U: superuser olmalı
mamonsu bootstrap -M mamonsu -U postgres -d mamonsu
```

`-x` eklerseniz ek metrikler için `pg_buffercache` gibi eklentiler de kurulur; `pg_buffercache` yoğun sunucuda ek yük getirebilir. Bootstrap atlanırsa metrikler yalnızca superuser ile toplanabilir; bu önerilmez.

**pg_hba.conf İzni:**
Mamonsu varsayılan olarak `localhost` üzerinden TCP ile bağlanır. `trust` kullanmayın: sunucudaki her kullanıcı bu rolle bağlanabilir.

```text
host    mamonsu   mamonsu   127.0.0.1/32   scram-sha-256
```

---

## 3. Zabbix Konfigürasyonu ve Template Dışa Aktarma

Mamonsu ayarları `/etc/mamonsu/agent.conf` dosyasında tutulur:

```ini
# Açıklamaları ayrı satıra yazın; değerin yanına yazılan açıklama değere karışabilir
[zabbix]
# Zabbix sunucusu
address = zabbix_sunucu_ipsi
# Zabbix'teki Host Name ile aynı olmalı!
client = pg_sunucu_adi

[postgres]
enabled = True
user = mamonsu
password = GucluParola
database = mamonsu
host = 127.0.0.1
port = 5432
```

Parola bu dosyada açık durur ve `%` karakteri içeremez. Dosyayı yalnızca `mamonsu` kullanıcısı okuyabilsin, sonra servisi başlatın:

```bash
sudo chown mamonsu /etc/mamonsu/agent.conf
sudo chmod 600 /etc/mamonsu/agent.conf
sudo service mamonsu restart
```

Zabbix sunucusunda grafikleri görebilmek için XML şablonu dışa aktarılır ve Zabbix arayüzünden içeri (import) aktarılır:
```bash
mamonsu export template template.xml
# Bu template.xml Zabbix arayüzünden yüklenir
```

---

## 4. Ekstra Yetenekler: Raporlama ve Tuning

Mamonsu sadece Zabbix'e veri yollamakla kalmaz, komut satırı üzerinden sistemin anlık röntgenini çekebilir:

**Sistem ve Veritabanı Raporu Almak:**
```bash
mamonsu report
# Sistem ve PostgreSQL özetini /tmp/report.txt dosyasına yazar (yol: --report-path)
```

**Konfigürasyon Önerisi (Tuning):**
```bash
mamonsu tune --dry-run
# Donanıma göre postgresql.conf önerilerini gösterir, hiçbir şeyi değiştirmez
# DİKKAT: --dry-run yazılmazsa sistem ve PostgreSQL ayarlarını doğrudan değiştirir
```
