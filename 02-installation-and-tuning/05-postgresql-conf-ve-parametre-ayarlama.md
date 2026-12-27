# PostgreSQL Yapılandırma (`postgresql.conf`) ve Parametre Yönetimi

PostgreSQL'in davranışlarını, performansını, bellek sınırlarını ve dosya konumlarını belirleyen çekirdek yapılandırma sistemi `postgresql.conf` dosyasına dayanır. Parametreleri ayarlamak için çeşitli yöntemler ve kapsamlar (scope) mevcuttur.

---

## 1. Temel Yapılandırma Dosyaları

PostgreSQL başlatıldığında (initdb), veri dizini (`$PGDATA`) içinde varsayılan olarak şu kritik dosyalar oluşur:

* **`postgresql.conf`:** Ana konfigürasyon dosyasıdır. Bellek, disk I/O, loglama ve bağlantı parametreleri burada tutulur.
* **`postgresql.auto.conf`:** SQL üzerinden `ALTER SYSTEM` komutuyla değiştirilen ayarların otomatik olarak yazıldığı dosyadır. Bu dosyadaki değerler `postgresql.conf` dosyasındakileri **ezip geçer (override eder)**. Kesinlikle manuel düzenlenmemelidir.
* **`pg_hba.conf`:** İstemci kimlik doğrulama (Host-Based Authentication) kurallarını belirler.
* **`pg_ident.conf`:** İşletim sistemi kullanıcıları ile PostgreSQL veritabanı kullanıcıları arasındaki haritalamayı (User Name Maps) yapar.

> [!TIP]
> Bu dosyaların yerleri varsayılan olarak `$PGDATA` içerisindedir ancak `postgres` başlatılırken komut satırından `config_file`, `hba_file` ve `ident_file` parametreleriyle farklı bir dizine de yönlendirilebilir.

---

## 2. Parametre Değiştirme ve Etki Alanları (Scope)

Parametreler, etkilemek istediğiniz alana ve süreye göre farklı komutlarla ayarlanır.

### Global Değişiklikler (`ALTER SYSTEM` ve `postgresql.conf`)
Sunucudaki tüm veritabanlarını ve tüm oturumları etkiler.

```sql
-- Tüm sunucu genelinde work_mem ayarını kalıcı olarak değiştir
ALTER SYSTEM SET work_mem = '32MB';
```
*Bu komut, değeri `postgresql.auto.conf` dosyasına yazar.*

> [!IMPORTANT]
> Global yapılandırma dosyalarında (`postgresql.conf` veya `ALTER SYSTEM` ile) yapılan değişikliklerin aktif olabilmesi için sunucunun konfigürasyonu **yeniden okuması** gerekir. SQL üzerinden `SELECT pg_reload_conf();` çalıştırarak veya işletim sisteminden `pg_ctl reload` komutunu göndererek (**SIGHUP** sinyali) sunucuyu kapatmadan ayarları geçerli kılabilirsiniz. `shared_buffers` veya `port` gibi bazı çekirdek parametreleri ise sunucunun baştan başlatılmasını (`restart`) zorunlu kılar.

### Veritabanı veya Rol (Kullanıcı) Bazlı Değişiklikler
Spesifik bir kullanıcı bağlandığında veya belirli bir veritabanı kullanıldığında devreye giren ayarlardır.

```sql
-- Sadece 'rapor_db' veritabanı için geçerli
ALTER DATABASE rapor_db SET work_mem = '64MB';

-- Sadece 'analist' kullanıcısı için geçerli
ALTER ROLE analist SET statement_timeout = '5min';
```

### Oturum (Session) Bazlı Değişiklikler (`SET` / `SHOW`)
Yalnızca mevcut aktif bağlantınız (oturumunuz) boyunca geçerli olan ayarlardır. İstemci bağlantısını kestiğinde değerler kaybolur ve diğer oturumları asla etkilemez.

```sql
-- Mevcut oturum için parametreyi değiştir
SET work_mem = '128MB';

-- Mevcut oturumdaki bir parametreyi görüntüle
SHOW work_mem;

-- Tüm parametreleri listele
SHOW ALL;
```

Yalnızca tek bir işlem için değiştirmek isterseniz `SET LOCAL` kullanın. Değer `COMMIT` veya `ROLLBACK` ile eski haline döner. PgBouncer transaction modunda güvenli yöntem de budur:

```sql
BEGIN;
SET LOCAL work_mem = '256MB';
SELECT musteri_id, sum(tutar) FROM siparisler GROUP BY musteri_id ORDER BY 2 DESC;
COMMIT;
```

### Aynı Ayar Birden Fazla Yerde Verilirse

Aşağıdaki listede **üstteki alttakini ezer**:

1. `SET LOCAL` ve `SET` (oturum)
2. İstemcinin bağlanırken gönderdiği ayar (`PGOPTIONS`)
3. `ALTER ROLE ... IN DATABASE ... SET`
4. `ALTER ROLE ... SET`
5. `ALTER DATABASE ... SET`
6. Sunucu başlatma satırı (`postgres -c ...`)
7. `postgresql.auto.conf` (`ALTER SYSTEM`)
8. `postgresql.conf` ve `include` ile eklenen dosyalar

"`postgresql.conf` dosyasını değiştirdim ama etki etmedi" sorununun en sık nedeni 7. sıradır: aynı ayar daha önce `ALTER SYSTEM` ile verilmiştir. Kaldırmak için:

```sql
ALTER SYSTEM RESET work_mem;
SELECT pg_reload_conf();
```

`ALTER ROLE` ve `ALTER DATABASE` ile verilen değerler yalnızca **yeni açılan** oturumlarda geçerlidir. Bağlantı havuzu kullanıyorsanız havuzdaki eski bağlantılar eski değerle çalışmaya devam eder.

---

## 3. Sistem Görünümleri (`pg_settings`)

Parametrelerin varsayılan değerleri, şu anki aktif değerleri, minimum/maksimum limitleri ve değişikliğin ne zaman aktif olacağı (restart gerektirip gerektirmediği) gibi detaylı bilgileri `pg_settings` kataloğundan sorgulayabilirsiniz.

```sql
SELECT name, setting, unit, context 
FROM pg_settings 
WHERE name = 'shared_buffers';
```
*(Buradaki `context` sütunu, ayarın nasıl değiştirilebileceğini belirtir: `postmaster` ise restart şarttır, `sighup` ise reload yeterlidir, `user` ise SET komutuyla anında değiştirilebilir).*

### Değer Nereden Geliyor?

```sql
SELECT name, setting, unit, source, sourcefile, sourceline
FROM pg_settings
WHERE source NOT IN ('default', 'override')
ORDER BY name;
```

Varsayılandan farklı ayarları ve hangi dosyanın kaçıncı satırından geldiklerini gösterir. Devraldığınız bir sunucuyu tanımanın en hızlı yoludur.

### Değişiklik Uygulandı mı?

```sql
-- 1. Reload öncesi: dosyalarda hatalı satır var mı?
SELECT sourcefile, sourceline, name, setting, error
FROM pg_file_settings
WHERE error IS NOT NULL;

-- 2. Reload sonrası: yeniden başlatma bekleyen ayar var mı?
SELECT name, setting FROM pg_settings WHERE pending_restart;
```

Dosyada sözdizimi hatası veya tanınmayan bir ayar adı varsa reload **dosyadaki hiçbir ayarı uygulamaz**; sunucu eski değerlerle çalışmayı sürdürür ve durumu yalnızca loga yazar. Bu yüzden ilk sorgu önemlidir. (`shared_buffers` gibi restart isteyen bir ayar değiştiyse ilk sorguda `setting could not be applied` satırı görünür; bu durumda hata değildir, restart gerekir.)

> [!WARNING]
> **Birimi yazmayı unutmayın.** `work_mem = 64` yazarsanız 64 MB değil **64 kB** olur. `shared_buffers = 4096` ise 4096 adet 8 kB'lık sayfa, yani 32 MB demektir. Her zaman `'64MB'`, `'4GB'` biçiminde yazın.

---

## 4. `postgresql.conf` Dosyasını Modüllere Bölme (`include`)

Büyük ve karmaşık mimarilerde yüzlerce satırlık tek bir `postgresql.conf` kullanmak yerine, ayarlar mantıksal parçalara bölünebilir.

`postgresql.conf` dosyasının en altına şu satırı ekleyerek modüler yapıya geçebilirsiniz:
```ini
include_dir = 'conf.d'
```

Böylece `$PGDATA/conf.d/` dizinindeki tüm `.conf` uzantılı dosyalar yüklenir. Alfabetik sırayla okundukları için çakışan (aynı) parametrelerde en son okunan dosyanın değeri geçerli olur.

Örnek kullanım:
* `conf.d/01_memory.conf`
* `conf.d/02_logging.conf`
* `conf.d/03_replication.conf`

---

## 5. Değerler Neye Göre Seçilir?

Varsayılanlar, PostgreSQL küçük bir makinede de açılabilsin diye çok düşüktür. Üretimde değiştirilmesi gereken ayar sayısı ise azdır. Aşağıdakiler etkisi en büyük olanlardır.

### Bellek

| Ayar | Varsayılan | Başlangıç değeri | Ne işe yarar? |
|---|---|---|---|
| `shared_buffers` | 128 MB | RAM'in %25'i | PostgreSQL'in kendi veri önbelleği (restart ister) |
| `effective_cache_size` | 4 GB | RAM'in %50–75'i | Yalnızca planlayıcıya **ipucu**; bellek ayırmaz |
| `work_mem` | 4 MB | 16–64 MB | Her sıralama ve hash işlemi için sınır |
| `maintenance_work_mem` | 64 MB | 512 MB – 2 GB | `CREATE INDEX`, `VACUUM`, yabancı anahtar ekleme |

**`shared_buffers` neden RAM'in tamamı değil?** PostgreSQL dosyaları işletim sistemi üzerinden okur; aynı veri işletim sisteminin önbelleğinde de durur. İki önbelleğin de yere ihtiyacı vardır. Resmi belge %40'ın üstünün genellikle ek yarar sağlamadığını söyler.

**`work_mem` neden tehlikeli?** Sınır bağlantı başına değil, **işlem başınadır**. İçinde iki sıralama ve bir hash olan sorgu bunu üç kez kullanabilir; hash işlemleri ayrıca `hash_mem_multiplier` (varsayılan 2.0) kadar fazlasını alabilir ve paralel çalışan her süreç kendi payını ayırır.

32 GB RAM'li sunucu için örnek hesap:

```text
Toplam RAM                               32 GB
- shared_buffers                          8 GB
- işletim sistemi, dosya önbelleği, bakım  8 GB
= sorgulara kalan                        16 GB

Aynı anda çalışan 100 sorgu × sorgu başına 2 işlem = 200
16 GB / 200 = ~80 MB  (kuramsal üst sınır)
```

Hesap 80 MB gösterse de genel değeri **32 MB** gibi temkinli tutun. Daha çok bellek isteyen raporlara özel değer verin: `ALTER ROLE raporcu SET work_mem = '256MB';`

Değerin yetip yetmediğini tahmin etmeyin, ölçün. Geçici dosya sayısı hızla artıyorsa sorgular belleğe sığmıyordur:

```sql
SELECT datname, temp_files, pg_size_pretty(temp_bytes) AS gecici_toplam, stats_reset
FROM pg_stat_database
WHERE datname = current_database();

-- 10 MB'tan büyük geçici dosya açan sorguları loga yaz
ALTER SYSTEM SET log_temp_files = '10MB';
SELECT pg_reload_conf();
```

### Checkpoint ve WAL

| Ayar | Varsayılan | Başlangıç değeri |
|---|---|---|
| `max_wal_size` | 1 GB | 4–16 GB |
| `min_wal_size` | 80 MB | 1 GB |
| `checkpoint_timeout` | 5 dk | 15 dk |
| `checkpoint_completion_target` | 0.9 | Değiştirmeyin |
| `wal_compression` | `off` | `lz4` (PG 15+; CPU karşılığında WAL'ı küçültür) |

Checkpoint, bellekteki değişmiş sayfaları veri dosyalarına yazar. Sık olursa disk yorulur ve WAL büyür: her checkpoint'ten sonra bir sayfanın **ilk** değişikliğinde sayfanın tamamı WAL'a yazılır. Seyrek olursa çökme sonrası açılış uzar, çünkü daha çok WAL yeniden işlenir. Amaç ikisi arasında denge kurmaktır.

`max_wal_size` değerini ölçerek seçin. Yoğun saatte 15 dakikada (yani bir `checkpoint_timeout` süresinde) üretilen WAL miktarına bakın:

```sql
SELECT pg_current_wal_lsn();      -- Örnek sonuç: 3A/7C000000. Not alın, 15 dakika bekleyin
SELECT pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), '3A/7C000000'));
```

Sonucun **en az iki katını** verin: 15 dakikada 3 GB üretiliyorsa `max_wal_size = 8GB` uygundur. Bu bir üst sınır değil hedeftir; replikasyon slot'u veya arşivleme geride kalırsa `pg_wal` dizini bunu aşabilir. Diskte pay bırakın.

### Disk ve Planlayıcı

| Ayar | Varsayılan | SSD / NVMe için |
|---|---|---|
| `random_page_cost` | 4.0 | 1.1 |
| `effective_io_concurrency` | 16 (PG 17 ve öncesi: 1) | 200 ile deneyin |

`random_page_cost = 4.0`, rastgele okumanın sıralı okumadan dört kat pahalı olduğunu varsayar. SSD'de fark çok küçüktür. Değer düzeltilmezse planlayıcı, indeks varken tüm tabloyu taramayı seçebilir.

### Zaman Sınırları

Hepsinin varsayılanı `0`, yani **sınırsızdır**. Unutulmuş tek bir işlem kilitleri tutar ve `VACUUM`'un temizliğini durdurur.

| Ayar | Neyi sınırlar? |
|---|---|
| `idle_in_transaction_session_timeout` | `BEGIN` açıp boşta bekleyen oturum |
| `statement_timeout` | Tek bir komutun süresi |
| `lock_timeout` | Kilit için bekleme süresi |
| `transaction_timeout` (PG 17+) | İşlemin toplam süresi |

İlki tüm sunucuda verilebilir. Diğer üçünü `postgresql.conf` içine yazmayın: yedekleme ve bakım işleri de kesilir. Bunları uygulama rolüne verin:

```sql
ALTER SYSTEM SET idle_in_transaction_session_timeout = '5min';
SELECT pg_reload_conf();

ALTER ROLE web_uygulamasi SET statement_timeout = '30s';
ALTER ROLE web_uygulamasi SET lock_timeout = '5s';
```

---

## 6. Örnek: 32 GB RAM, 8 Çekirdek, SSD, Web Uygulaması

```ini
# conf.d/01_memory.conf
shared_buffers = 8GB                    # RAM'in %25'i (restart)
effective_cache_size = 24GB             # RAM'in %75'i, bellek ayırmaz
work_mem = 32MB                         # İşlem başına; yukarıdaki hesaba göre temkinli
maintenance_work_mem = 1GB
autovacuum_work_mem = 512MB             # Temizlik süreci başına; en fazla 3 x 512 MB

# conf.d/02_wal.conf
max_wal_size = 8GB
min_wal_size = 1GB
checkpoint_timeout = 15min

# conf.d/03_planner.conf
random_page_cost = 1.1                  # SSD
effective_io_concurrency = 200

# conf.d/04_connections.conf
max_connections = 200                   # Daha fazlası için PgBouncer (restart)
idle_in_transaction_session_timeout = 5min

# conf.d/05_logging.conf
log_min_duration_statement = 1s         # 1 saniyeden uzun sorgular
log_temp_files = 10MB
log_lock_waits = on
log_autovacuum_min_duration = 1min
```

Bu değerler başlangıç noktasıdır. Aynı donanımda **raporlama** ağırlıklı bir sistemde bağlantı sayısı düşük (30–50), `work_mem` yüksek (128–256 MB) tutulur.

### Güvenli Değiştirme Sırası

1. Şu anki değeri ve ölçümü (süre, geçici dosya, checkpoint sayısı) not alın.
2. **Tek seferde tek ayar** değiştirin; aksi halde hangisinin etki ettiği anlaşılmaz.
3. `pg_file_settings` ile hata denetimi yapın, reload veya restart edin.
4. En az bir yoğun gün boyunca izleyin, işe yaramadıysa geri alın.

---

## 7. Sunucu Ayar Yüzünden Açılmıyorsa

`shared_buffers` gibi bir değer çok yüksek verilirse sunucu açılmaz; açılmadığı için `ALTER SYSTEM RESET` de çalıştırılamaz. Başlatma satırı dosyaları ezdiğinden, ayarı geçici olarak oradan düzeltin:

```bash
# postgres kullanıcısıyla. Neden açılmadığını görün:
tail -n 30 /var/lib/pgsql/16/data/log/postgresql-*.log

# Hatalı ayarı geçici olarak ezerek başlatın
/usr/pgsql-16/bin/pg_ctl start -D /var/lib/pgsql/16/data -o "-c shared_buffers=256MB"

# Kalıcı değeri düzeltin, sonra kapatın
psql -c "ALTER SYSTEM SET shared_buffers = '4GB'"
/usr/pgsql-16/bin/pg_ctl stop -D /var/lib/pgsql/16/data -m fast
```

Ardından root ile servisi normal yoldan başlatın: `systemctl start postgresql-16`

---

## 8. Sık Yapılan Hatalar

* **İnternetten bulunan ayar dosyasını kopyalamak:** Değerler başka bir RAM, disk ve iş yüküne aittir.
* **`work_mem` değerini tüm sunucuda çok yükseltmek:** Test ortamında hızlandırır; yüzlerce bağlantı altında belleği bitirir ve Linux sunucuyu (OOM killer) sonlandırabilir.
* **`max_connections` değerini sorun çıktıkça artırmak:** Her bağlantı ayrı bir süreçtir. Çoğu zaman asıl ihtiyaç bağlantı havuzudur.
* **`fsync = off` yapmak:** Hız kazandırır ama elektrik kesintisinde veritabanı **onarılamaz biçimde bozulabilir**. Üretimde asla kullanmayın.
* **`synchronous_commit = off` ile karıştırmak:** Bu ayar veritabanını bozmaz, ancak çökmede son saniyeden kısa sürede onaylanmış işlemler kaybolabilir. Yalnızca kaybı kabul edilebilir verilerde (örneğin tıklama kaydı) kullanın.
* **Hem dosyayı hem `ALTER SYSTEM`'i kullanmak:** Birini seçin. Ayarlar Ansible gibi bir araçla yönetiliyorsa PG 17+ sürümünde `allow_alter_system = off` ile diğer yolu kapatabilirsiniz.
