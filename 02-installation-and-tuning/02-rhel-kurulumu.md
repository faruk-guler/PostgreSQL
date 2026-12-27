# RHEL / Rocky Linux / AlmaLinux Kurulum Rehberi

> **Bölüm Kapsamı:** RHEL / Rocky Linux / AlmaLinux Kurulum Rehberi

Bu doküman, PostgreSQL'in Red Hat Enterprise Linux, Rocky Linux ve AlmaLinux dağıtımlarında nasıl kurulacağını anlatır.

---

## 1. Desteklenen Platformlar

PostgreSQL Yum Repository, Red Hat ailesi dağıtımların tümünü destekler:

- RHEL (Red Hat Enterprise Linux)
- Rocky Linux
- AlmaLinux
- Oracle Linux

PGDG, her ana sürümün son küçük sürümlerini hedefler; işletim sisteminizi güncel tutun.

> [!WARNING]
> Fedora sunucu dağıtımları için önerilmez (kısa destek döngüsü nedeniyle). Production ortamları için RHEL/Rocky/AlmaLinux kullanın.

---

## 2. Kurulum Yöntemleri

### Yöntem 1: PostgreSQL Yum Repository (Önerilen - En Güncel Sürüm)

```bash
# 1. Varsayılan postgresql modülünü devre dışı bırakın (RHEL 8/9 için, çakışmayı önler)
sudo dnf -y module disable postgresql

# 2. PGDG Repository RPM'ini kurun
# RHEL/Rocky/AlmaLinux 10 için:
sudo dnf install -y https://download.postgresql.org/pub/repos/yum/reporpms/EL-10-x86_64/pgdg-redhat-repo-latest.noarch.rpm

# RHEL/Rocky/AlmaLinux 9 için:
# sudo dnf install -y https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-x86_64/pgdg-redhat-repo-latest.noarch.rpm

# RHEL/Rocky/AlmaLinux 8 için:
# sudo dnf install -y https://download.postgresql.org/pub/repos/yum/reporpms/EL-8-x86_64/pgdg-redhat-repo-latest.noarch.rpm

# 3. PostgreSQL Server'ı kurun (18 yerine istediğiniz sürümü yazın)
sudo dnf install -y postgresql18-server

# 4. Veritabanını initialize edin (Sadece ilk kurulumda)
sudo /usr/pgsql-18/bin/postgresql-18-setup initdb

# 5. Servisi başlatın ve otomatik açılışa ekleyin
sudo systemctl enable postgresql-18
sudo systemctl start postgresql-18

# 6. Dışarıdan bağlanılacaksa portu yalnızca uygulama ağına açın
sudo firewall-cmd --permanent --add-rich-rule='rule family="ipv4" source address="10.0.0.0/24" port port="5432" protocol="tcp" accept'
sudo firewall-cmd --reload
```

### Yöntem 2: Dağıtım Deposundan (Varsayılan Sürüm)

Eğer en son sürüm yerine dağıtımın varsayılan sürümünü kullanmak isterseniz:

```bash
# Doğrudan kurulum
sudo dnf install -y postgresql-server

# Post-installation (RHEL/Rocky/AlmaLinux 10, 9, 8 veya Fedora 43+ için)
sudo postgresql-setup --initdb
sudo systemctl enable postgresql.service
sudo systemctl start postgresql.service
```

---

## 3. Dağıtım Varsayılan Sürümleri

Sürümler zamanla eklenir. Kendi sisteminizdekini şu komutlarla görün:

```bash
dnf module list postgresql        # RHEL/Rocky/AlmaLinux 8 ve 9
dnf info postgresql-server        # RHEL/Rocky/AlmaLinux 10, Fedora
```

| Dağıtım | Sürümler |
| :--- | :--- |
| RHEL/Rocky/AlmaLinux 10    | 16                                   |
| RHEL/Rocky/AlmaLinux 9     | 16, 15, 13 (modüller ile)            |
| RHEL/Rocky/AlmaLinux 8     | 15, 13, 12, 10, 9.6 (modüller ile)   |
| Fedora 45                  | 18                                   |
| Fedora 44                  | 18                                   |

---

## 4. Paket Listesi

| PGDG paketi | Dağıtım paketi | Açıklama |
| :--- | :--- | :--- |
| `postgresql18` | `postgresql` | İstemci araçları (`psql`, `pg_dump`) |
| `postgresql18-server` | `postgresql-server` | Veritabanı sunucusu |
| `postgresql18-contrib` | `postgresql-contrib` | Ek modüller (`pg_stat_statements` vb.) |
| `postgresql18-devel` | `postgresql-server-devel` | C ile eklenti geliştirme dosyaları |
| `postgresql18-libs` | `libpq` | İstemci kütüphanesi |

---

## 5. Dosya Konumları

- **Konfigürasyon:** `/var/lib/pgsql/18/data/postgresql.conf`
- **Erişim Kontrolü:** `/var/lib/pgsql/18/data/pg_hba.conf`
- **Veri Dizini:** `/var/lib/pgsql/18/data/`
- **Log Dizini:** `/var/lib/pgsql/18/data/log/`

---

## 6. İlk Adımlar

```bash
# Servisi kontrol et
sudo systemctl status postgresql-18

# postgres kullanıcısına geç
sudo -i -u postgres

# psql'e bağlan
psql

# Şifre belirle
\password postgres

# Çıkış
\q
exit
```

---

## 7. Kaldırma (Uninstallation)

```bash
# 1. Servisi durdur
sudo systemctl stop postgresql-18
sudo systemctl disable postgresql-18

# 2. Paketleri kaldır
sudo dnf remove -y 'postgresql18*'

# 3. Veri ve konfigürasyon dizinlerini sil
sudo rm -rf /var/lib/pgsql/18
sudo rm -rf /usr/pgsql-18

# 4. Repository'yi kaldır (opsiyonel)
sudo dnf remove -y pgdg-redhat-repo

# 5. Postgres kullanıcısını kaldır (opsiyonel)
# DİKKAT: -r, /var/lib/pgsql altındaki DİĞER sürümlerin verisini de siler
sudo userdel -r postgres
```

> [!CAUTION]
> Veri dizinini silmeden önce mutlaka yedek aldığınızdan emin olun!
