# Güvenlik Sertleştirme (Security Hardening)

> **Bölüm Kapsamı:** SSL/TLS Şifreleme, Disk Şifreleme, SCRAM-SHA-256, Security Invoker View ve SSH Tüneli

---

## 1. Network Encryption (SSL/TLS)

Varsayılan olarak PostgreSQL bağlantıları şifresiz olabilir. Araya giren biri (Man-in-the-Middle) veriyi okuyabilir.

### Sertifika Oluşturma (Self-Signed)

```bash
# 1. Private Key oluştur (Şifresiz)
openssl genrsa -out server.key 2048
chmod 400 server.key # Sadece sahibi okuyabilsin

# 2. Sertifika (CRT) oluştur
openssl req -new -x509 -days 3650 -nodes -text -out server.crt \
  -key server.key -subj "/CN=db.example.com"

# 3. Dosyaları veri dizinine taşı
mv server.key server.crt /var/lib/pgsql/16/data/
chown postgres:postgres /var/lib/pgsql/16/data/server.*
```

### Konfigürasyon (postgresql.conf)

```ini
ssl = on
ssl_cert_file = 'server.crt'
ssl_key_file = 'server.key'
ssl_min_protocol_version = 'TLSv1.2'
# İstemcilerin de sertifika zorunluluğu olsun mu? (Mutual TLS)
# ssl_ca_file = 'root.crt'
```

Sertifika yenilendiğinde yeniden başlatma gerekmez; `SELECT pg_reload_conf();` yeterlidir. Kendinden imzalı sertifikada istemcilere `server.crt` dosyasını `sslrootcert` olarak dağıtın.

### Zorlama (pg_hba.conf)

Sadece SSL bağlantılarını kabul et:

```bash
# Sadece SSL bağlantılarına izin ver (hostssl)
hostssl  all  all  0.0.0.0/0  scram-sha-256
```

`hostssl` satırı tek başına SSL'i **zorunlu kılmaz**: altında aynı adresi kabul eden bir `host` satırı varsa şifresiz bağlantı ona düşer. O satırları kaldırın veya onların **üstüne** `hostnossl all all 0.0.0.0/0 reject` ekleyin.

### Karşılıklı Doğrulama (Mutual TLS / mTLS)

Parola kullanımını tamamen kaldırmak veya çift katmanlı güvenlik sağlamak için sunucunun da istemciyi sertifika ile doğrulamasını zorunlu kılabilirsiniz:

1. `postgresql.conf` içine kök CA tanımını ekleyin:
   ```ini
   ssl = on
   ssl_ca_file = 'root.crt'
   ```
2. `pg_hba.conf` üzerinde `clientcert=verify-full` zorunluluğu getirin:
   ```bash
   # İstemci hem geçerli bir sertifika sunmalı hem de sertifikadaki CN kullanıcı adı ile eşleşmeli
   hostssl  all  all  10.0.0.0/8  cert

   # Çift katman: sertifika + parola
   # hostssl  all  all  10.0.0.0/8  scram-sha-256 clientcert=verify-full
   ```

### Sunucu Sahtekarlığını Önleme (Preventing Server Spoofing)

PostgreSQL servisi durduğunda, aynı sunucudaki yetkisiz bir yerel kullanıcı veya ağdaki sahte bir makine 5432 portunu veya Unix soketini dinlemeye başlayarak istemcilerin gönderdiği parolaları ve sorguları ele geçirebilir (Server Spoofing).

#### 1. Ağ Bağlantılarında (TCP/IP) Sahtekarlık Koruması
İstemciler bağlanırken varsayılan `sslmode=prefer` yerine mutlaka sertifika zincirini ve sunucu adını doğrulayan modları kullanmalıdır:
- **`sslmode=require`**: Şifreler ama sunucunun kimliğini doğrulamaz; sahte sunucuya karşı korumaz.
- **`sslmode=verify-ca`**: Sunucu sertifikasının güvenilir bir CA tarafından imzalandığını doğrular.
- **`sslmode=verify-full`**: En güvenli moddur. CA doğrulamasına ek olarak sunucu sertifikasındaki Common Name (CN) veya SAN alanının bağlanılan ana makine adı (`host`) ile birebir eşleştiğini denetler.

```bash
# Güvenli psql bağlantı dizesi örneği:
psql "host=db.example.com port=5432 dbname=production user=appuser sslmode=verify-full sslrootcert=/etc/ssl/certs/root.crt"
```

#### 2. Yerel Soket Bağlantılarında Sahtekarlık Koruması (`requirepeer`)
Kötü niyetli yerel kullanıcıların sahte Unix domain socket oluşturmasını engellemek için iki temel tedbir alınır:

1. **Soket Dizini İzinleri:** `unix_socket_directories = '/var/run/postgresql'` dizini `postgres` kullanıcısına ait olmalı ve başka kullanıcılar buraya **yazamamalıdır** (örn. `chmod 0755`; `/tmp` kullanmayın).
2. **`requirepeer` Parametresi:** İstemcinin bağlandığı soket sürecinin işletim sistemi sahibinin `postgres` olduğunu teyit etmesini sağlar:

```bash
# Soket sürecinin sahibi 'postgres' değilse bağlantı anında reddedilir:
psql "dbname=postgres requirepeer=postgres"
```

#### 3. GSSAPI / Kerberos Ağ Şifrelemesi
Kurumsal Active Directory veya Kerberos ortamlarında SSL yerine veya SSL ile birlikte GSSAPI ağ şifrelemesi kullanılabilir:
- `pg_hba.conf`: `hostgssenc all all 10.0.0.0/8 gss include_realm=1 krb_realm=EXAMPLE.COM`
- İstemci tarafında: `gssencmode=require`

---

## 2. Transparent Data Encryption (TDE)

PostgreSQL (Community sürüm) maalesef Oracle veya MSSQL gibi yerleşik "TDE" (Veri dosyasını şifreleme) özelliğine **henüz** sahip değildir.

### Çözüm: Disk Encryption (LUKS)

Veritabanı dosyalarının durduğu diski (`/var/lib/pgsql`) işletim sistemi seviyesinde şifrelemek en güvenli ve performanslı yoldur.

1. Linux LUKS (Linux Unified Key Setup) kullanarak bölümü şifreleyin.
2. Sunucu açılırken şifreyi girip diski mount edin.
3. PostgreSQL servisini başlatın.
*(Diskin çalınması durumunda veriler okunamaz olur.)*

---

## 3. SCRAM Authentication (Modern Kimlik Doğrulama)

Eski `md5` yöntemi artık güvensizdir: saklanan hash ele geçirilirse parola bilinmeden giriş yapılabilir. PG 18'de kullanımdan kaldırılacağı duyuruldu ve uyarı vermeye başladı; ileride tamamen silinecektir. PostgreSQL 10+ ile gelen `scram-sha-256` (Salted Challenge Response Authentication Mechanism) standarttır.

### Neden SCRAM?

1. **Sunucuda şifre tutulmaz:** Tuzlanmış ve binlerce kez özetlenmiş bir doğrulayıcı tutulur; ele geçirilse de doğrudan girişe yaramaz.
2. **Man-in-the-Middle koruması:** Server sahte ise istemci bunu anlar.
3. **PCI-DSS Uyumlu:** Modern güvenlik standartlarını karşılar.

```ini
# postgresql.conf
password_encryption = scram-sha-256
```

Hâlihazırda MD5 ile şifrelenmiş kullanıcılar (`SELECT rolname FROM pg_authid WHERE rolpassword LIKE 'md5%';`) varsa, şifrelerini yenilemeleri gerekir (Otomatik dönüşmez):

```sql
-- 1. Önce şifreleme yöntemini değiştir
SET password_encryption = 'scram-sha-256';
-- 2. Sonra şifreyi yenile (Otomatik olarak SCRAM hash üretilir)
ALTER ROLE app_user WITH PASSWORD 'yeniGucluSifre';
```

---

## 4. Security Invoker Views (PG 15+)

Normalde View'lar, **oluşturan kişinin** (owner) yetkileriyle çalışır (Security Definer). Bu bazen güvenlik açığı yaratır. PostgreSQL 15 ile, View'ın **sorguyu çalıştıran kişinin** yetkileriyle çalışması özelliği geldi.

```sql
CREATE VIEW v_sensitive_data
WITH (security_invoker = true) -- Kritik ayar
AS
SELECT * FROM sensitive_table;

-- Artık 'v_sensitive_data' sorgulandığında, sorgulayan kullanıcının
-- 'sensitive_table' üzerinde yetkisi olup olmadığı kontrol edilir.
```

---

## 5. SSH Tünelleme ile Güvenli Uzak Yönetim (SSH Port Forwarding)

Production ortamlarında PostgreSQL'in varsayılan **5432 portunu doğrudan genel internete (Public IP) açmak en büyük güvenlik açıklarından biridir**. Doğrudan açık portlar sürekli kaba kuvvet (brute-force) parola denemelerine ve potansiyel ağ zafiyetlerine maruz kalır.

En güvenli kurumsal pratik, 5432 portunu yalnızca yerel sunucuya (`localhost` / `127.0.0.1`) veya iç özel ağa bağlamak ve uzaktan yönetim için **SSH Tüneli (SSH Tunneling)** kullanmaktır.

### a. SSH Yerel Port Yönlendirme (Local Port Forwarding)

Kendi yerel bilgisayarınızdaki rastgele bir boş portu (örneğin 5433), uzak sunucunun yerel PostgreSQL portuna (5432) tünelleyin:

```bash
# Yerel 5433 portunu uzak sunucunun yerel 5432 portuna bağla (-N: sadece tünel aç, kabuk açma)
ssh -L 5433:localhost:5432 -i ~/.ssh/id_rsa dba_user@db-server.example.com -N
```

### b. Bağlantıyı Sağlama

Tünel arka planda çalışırken, artık yerel makinenizden sanki veritabanı kendi bilgisayarınızdaymış gibi bağlanabilirsiniz:

```bash
# Yerel 5433 portuna bağlanın:
psql -h localhost -p 5433 -U postgres -d ecommerce_prod
```

### c. pgAdmin ve DBeaver Entegrasyonu

DBeaver, DataGrip veya pgAdmin gibi görsel araçlarda bağlantı ayarlarında:
1. **Main:** Host = `localhost`, Port = `5432`, DB = `ecommerce_prod`
2. **SSH Sekmesi:**
   - Use SSH Tunnel = **Açık**
   - Host = `db-server.example.com` (Port 22)
   - Authentication = Public Key (`~/.ssh/id_rsa`)

Bu sayede veritabanı portunu dışarı açmadan tüm DBA araçlarınızı uçtan uca şifreli olarak kullanabilirsiniz.
