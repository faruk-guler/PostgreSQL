# Güvenlik, Kimlik Doğrulama ve Yetkilendirme

PostgreSQL veritabanı güvenliği iki temel katmandan oluşur: Dışarıdan veritabanına bağlantı (pg_hba.conf) ve veritabanı içi erişim yetkileri (GRANT ve RLS).

---

## 1. Host Bazlı Kimlik Doğrulama (`pg_hba.conf`)

Bir uygulamanın veya kullanıcının PostgreSQL'e bağlanabilmesi için önce `pg_hba.conf` dosyasından vize alması gerekir. Dosyadaki satırlar yukarıdan aşağıya doğru okunur; eşleşen ilk kural uygulanır.

**Yazım Formatı:**
`TYPE  DATABASE  USER  ADDRESS  METHOD`

```text
# ÖRNEK pg_hba.conf DOSYASI

# 1. Local (Unix Socket) üzerinden postgres kullanıcısı şifresiz girebilir (peer)
local   all             postgres                                peer

# 2. Raporlama kullanıcısı kendi makinesinden bağlanabilir (parola ile)
host    satis_db        raporcu         192.168.1.100/32        scram-sha-256

# 3. Yazılımcılar tüm IP'lerden, sadece SSL zorunluluğu ile bağlanabilir
hostssl all             +developer_grubu 0.0.0.0/0              scram-sha-256

# 4. Kalan TÜM bağlantı taleplerini reddet (Güvenlik)
host    all             all             0.0.0.0/0               reject
```

### Bağlantı (Method) Türleri
*   **`trust`:** Şifre sormadan koşulsuz alır. Üretimde localhost için de kullanmayın: sunucudaki her süreç istediği rolle bağlanabilir.
*   **`scram-sha-256`:** En güvenli şifreli doğrulama metodudur (MD5 artık eskimiştir).
*   **`peer`:** Linux işletim sistemindeki kullanıcı adınız neyse (Örn: postgres), veritabanına da o kullanıcıyla şifresiz girmenizi sağlar (Sadece `local` için).
*   **`cert`:** İstemci sertifikasıyla parolasız giriş (yalnızca `hostssl`).
*   **`oauth`** (PG 18+): Kurumsal kimlik sağlayıcıdan (Keycloak, Entra ID vb.) alınan token ile giriş. Sunucuda `oauth_validator_libraries` ile bir doğrulama eklentisi gerekir.
*   **`ldap`, `gss`:** Kurumsal dizin (LDAP / Active Directory) ve Kerberos. (`radius` PG 19'da kaldırıldı.)
*   **`reject`:** Koşulsuz reddeder (Kara liste).

`pg_hba.conf` değişikliğini uygulamadan önce hata denetimi yapın: `SELECT * FROM pg_hba_file_rules WHERE error IS NOT NULL;` ardından `SELECT pg_reload_conf();`

### LDAP / Active Directory ile Giriş

Kullanıcı kurumsal parolasıyla bağlanır; PostgreSQL parolayı saklamaz, LDAP sunucusuna sorar. LDAP yalnızca **parolayı** doğrular: rol veritabanında önceden bulunmalıdır, yetkiler de `GRANT` ile verilir.

**1. Rolleri oluşturun.** Rol adı dizindeki kullanıcı adıyla aynı olmalı, parola verilmez:

```sql
CREATE ROLE ldap_kullanicilari NOLOGIN;
CREATE ROLE "ayse.yilmaz" LOGIN IN ROLE ldap_kullanicilari;
```

**2. `pg_hba.conf` satırını ekleyin.** Aşağıdaki iki yöntemden birini seçin; ikisinin seçenekleri aynı satırda karıştırılamaz. Satır, `reject` kuralından önce gelmelidir:

```text
# Yöntem A - Doğrudan bağlanma (simple bind): AD'ye SIRKET\kullanici olarak giriş yapılır
hostssl all  +ldap_kullanicilari  10.0.0.0/8  ldap ldapserver=dc1.sirket.local ldaptls=1 ldapprefix="SIRKET\"

# Yöntem B - Ara ve bağlan (search+bind): servis hesabı kullanıcıyı bulur, sonra onun parolasıyla bağlanır
hostssl all  +ldap_kullanicilari  10.0.0.0/8  ldap ldapserver="dc1.sirket.local dc2.sirket.local" ldaptls=1 ldapbasedn="OU=Personel,DC=sirket,DC=local" ldapbinddn="CN=svc_postgres,OU=Servis,DC=sirket,DC=local" ldapbindpasswd="ServisParolasi" ldapsearchattribute=sAMAccountName
```

Yalnızca belirli bir AD grubunun girmesi için Yöntem B'de `ldapsearchattribute` yerine filtre kullanın:

```text
ldapsearchfilter="(&(sAMAccountName=$username)(memberOf=CN=DB_Kullanicilari,OU=Gruplar,DC=sirket,DC=local))"
```

| Seçenek | Açıklama |
|---|---|
| `ldapserver` | LDAP sunucusu; birden fazlası boşlukla ayrılır (biri kapalıysa diğeri denenir) |
| `ldaptls=1` | LDAP bağlantısını StartTLS ile şifreler (port 389) |
| `ldapscheme=ldaps` | `ldaptls` yerine LDAPS kullanır (port 636) |
| `ldapbasedn` | Kullanıcının aranacağı dizin dalı |
| `ldapsearchattribute` | Kullanıcı adının arandığı alan: AD'de `sAMAccountName`, OpenLDAP'ta `uid` (varsayılan) |

**3. Sertifikayı tanıtın.** LDAP sunucusunun sertifikası kurum içi CA ile imzalıysa, CA dosyasını PostgreSQL sunucusundaki OpenLDAP ayarına yazın (RHEL: `/etc/openldap/ldap.conf`, Debian: `/etc/ldap/ldap.conf`):

```text
TLS_CACERT /etc/pki/tls/certs/sirket-ca.pem
```

**4. Önce LDAP'ı, sonra PostgreSQL'i deneyin.** `ldapsearch` için RHEL'de `openldap-clients`, Debian'da `ldap-utils` paketi gerekir:

```bash
# Servis hesabı kullanıcıyı bulabiliyor mu? (-ZZ: StartTLS zorunlu, -W: parolayı sorar)
ldapsearch -x -ZZ -H ldap://dc1.sirket.local -W \
  -D "CN=svc_postgres,OU=Servis,DC=sirket,DC=local" \
  -b "OU=Personel,DC=sirket,DC=local" "(sAMAccountName=ayse.yilmaz)" dn

# pg_hba.conf yeniden yüklendikten sonra giriş denemesi
psql "host=db1.sirket.local dbname=satis_db user=ayse.yilmaz sslmode=require"
```

> [!WARNING]
> - `ldaptls` ve `ldaps` yalnızca PostgreSQL ile LDAP sunucusu arasını şifreler. İstemci parolayı PostgreSQL'e **düz metin** gönderir; bu yüzden satır `host` değil **`hostssl`** olmalıdır.
> - `ldapbindpasswd` dosyada açık durur. Servis hesabına yalnızca dizin okuma yetkisi verin, `pg_hba.conf` iznini `0600` (veya `0640`) tutun.
> - LDAP sunucusu kapanırsa bu kullanıcılar giremez. `postgres` için `local ... peer` satırını koruyun, uygulama hesaplarında `scram-sha-256` kullanın.
> - İşten ayrılan kişinin AD hesabı kapatılınca yeni giriş yapamaz, ancak açık oturumu kapanmaz ve rolü silinmez.

**Sık görülen sorunlar** (istemciye ayrıntı gösterilmez, asıl neden sunucu logundadır):
- **Rol yok veya harf farkı var:** AD büyük/küçük harf ayırmaz, PostgreSQL ayırır. `Ayse.Yilmaz` ile giriş, `ayse.yilmaz` rolüyle eşleşmez. Rol `ldap_kullanicilari` üyesi sayılmadığı için LDAP satırı atlanır ve bağlantıyı `reject` kuralı keser.
- **`could not start LDAP TLS session`:** CA sertifikası tanıtılmamıştır veya `ldapserver` değeri sertifikadaki adla uyuşmuyordur (IP yerine tam sunucu adı yazın).
- **Arama `Operations error` veriyor:** AD'de arama kökü tüm etki alanıysa (`DC=sirket,DC=local`) yönlendirmeler (referral) buna yol açabilir. `ldapbasedn` değerini bir OU'ya daraltın.

---

## 2. SQL Erişim Yetkileri (GRANT / REVOKE)

Bağlantı sağlandıktan sonra, tablolar ve nesneler üzerindeki işlemler yetkilere tabidir. Yeni oluşturulan bir tablo sadece sahibine (Owner) aittir, kimse okuyamaz.

```sql
-- 1. Tabloyu Okuma ve Yazma yetkisi verme
GRANT SELECT, INSERT, UPDATE, DELETE ON musteri_listesi TO satis_uygulamasi;

-- 2. Sadece belirli bir kolonu (Örn: Maas) güncelleme yetkisi verme
GRANT UPDATE (maas) ON personel TO ik_uzmani;

-- 3. Verilen bir yetkiyi geri alma (REVOKE)
REVOKE DELETE ON musteri_listesi FROM satis_uygulamasi;
```

### 🔴 Çapraz VTYS Analizi: `DENY` Komutu Neden PostgreSQL'de Yoktur?

Microsoft SQL Server ve Sybase gibi bazı veritabanlarında `GRANT`, `REVOKE`'un yanı sıra açık bir **`DENY`** komutu bulunur:
* **MS SQL Server Yaklaşımı:** Bir kullanıcıya veya gruba `DENY SELECT ON Tablo TO Kullanici;` dendiğinde, o kullanıcı başka bir grup üzerinden `GRANT` almış olsa bile `DENY` her zaman önceliklidir (Explicit Deny trumps Grant).
* **PostgreSQL Yaklaşımı (Closed-World Assumption):** PostgreSQL'de açık bir `DENY` komutu **yoktur**. PostgreSQL "Varsayılan Olarak Kapalı" (Whitelisting) modelini benimser. Bir role açıkça yetki (`GRANT`) verilmediği sürece zaten o nesneye erişemez. Eğer bir grubun yetkisinden dolayı erişiyorsa:
  1. `REVOKE` ile yetki geri alınır.
  2. Role `NOINHERIT` özelliği verilerek grup izinlerini otomatik devralması engellenir. PG 16+ sürümünde bu nitelik mevcut üyelikleri etkilemez; `GRANT grup TO rol WITH INHERIT FALSE;` kullanın.
  3. Satır veya işlem bazlı yasaklama gerekiyorsa **Row Level Security (RLS)** ile negatif politika (`RESTRICTIVE POLICY`) tanımlanır.

### 🛡️ Veri Yönetim Komutları (DAC - Data Administration Commands): START/STOP AUDIT
Geleneksel SQL ders kitaplarında ve eski standartlarda sistem denetimi `START AUDIT` / `STOP AUDIT` komutlarıyla tanımlanır. 
Modern PostgreSQL'de denetim (audit trail) şu yöntemlerle kurumsal seviyede yönetilir:
* **Yerleşik Loglama:** `log_statement = 'ddl'` veya `'mod'` parametreleri ile DDL/DML hareketlerini log dosyalarına yazdırma.
* **`pgaudit` Eklentisi:** ANSI-SQL DAC gereksinimlerini karşılayan, PCI-DSS ve SOC2 uyumlu endüstri standardı PostgreSQL denetim motoru.

> [!WARNING]
> PostgreSQL 14 ve öncesinde her kullanıcı `public` şemasında nesne oluşturabilir. PostgreSQL 15'ten itibaren bu yetki varsayılan olarak kapalıdır; ancak eski sürümden yükseltilen veya geri yüklenen veritabanlarında **açık kalmış olabilir**. Kapatmak için: `REVOKE CREATE ON SCHEMA public FROM PUBLIC;`

---

## 3. Satır Bazlı Güvenlik (Row Level Security - RLS)

Sadece tabloya değil, **tablonun içindeki satırlara** da erişim kısıtlaması getirilebilir. Çok kullanıcılı SaaS uygulamalarında (Tenant Data Isolation) mükemmeldir.

Örneğin, her satış elemanı sadece **kendi girdiği** müşterileri görebilsin:

```sql
-- 1. RLS özelliğini tablo üzerinde aktif et (Politika yoksa tablo sahibi dışındaki roller hiçbir satırı göremez)
ALTER TABLE musteriler ENABLE ROW LEVEL SECURITY;

-- 2. Bir kural (Politika) yaz
CREATE POLICY satici_kendi_musterisini_gorur ON musteriler 
FOR ALL 
USING (satici_kullanici_adi = current_user)        -- Görülen, değiştirilen ve silinen satırlar
WITH CHECK (satici_kullanici_adi = current_user);  -- Eklenen ve güncellenen yeni değerler

-- 3. Test et
GRANT SELECT, INSERT, UPDATE, DELETE ON musteriler TO ali;
SET ROLE ali;
SELECT * FROM musteriler;   -- Yalnızca ali'nin satırları
RESET ROLE;
```

> [!WARNING]
> - **Tablo sahibi** RLS'den etkilenmez. Uygulama tablo sahibi rolüyle bağlanıyorsa `ALTER TABLE musteriler FORCE ROW LEVEL SECURITY;` gerekir.
> - **Superuser** ve `BYPASSRLS` nitelikli roller her zaman her satırı görür.
