# PostgreSQL ve İlişkisel Veritabanı Terimleri Sözlüğü

Bu sözlük; Türkiye Bilişim Derneği (TBD) Bilişim Terimleri Standartları, PostgreSQL Resmi Kılavuzu ve kurumsal DBA literatürü esas alınarak hazırlanmış, Türkçe ve İngilizce karşılıkları ile teknik açıklamaları içeren kapsamlı bir başvuru kılavuzudur.

---

## Terimler Tablosu

| İngilizce Terim | Türkçe Karşılığı | Teknik Tanım ve Açıklama |
| :--- | :--- | :--- |
| **Aggregate Function** | Toplama / Özetleme Fonksiyonu | Birden çok satırı girdi olarak alıp tek bir özet değer üreten fonksiyon (`COUNT`, `SUM`, `AVG`). |
| **Archiving** | Arşivleme | Dolan WAL segment dosyalarının (`16 MB`) kalıcı bir harici depolama veya yedekleme alanına aktarılması (`archive_command`). |
| **Atomicity** | Bölünmezlik (Atomiklik) | ACID prensibinin ilki; bir hareket (transaction) içindeki işlemlerin ya hep birlikte gerçekleşmesi ya da hiçbirinin gerçekleşmemesi kuralı. |
| **Audit** | Denetim | Veritabanında kimin, ne zaman, hangi veriyi değiştirdiğini veya hangi sorguyu çalıştırdığını kayıt altına alma faaliyeti. |
| **Autovacuum** | Otomatik Temizleme | Arka planda ölü satırları (`dead tuples`) temizleyen, FSM ve VM'i güncelleyen ve tablo istatistiklerini (`ANALYZE`) toplayan otomatik mekanizma. |
| **Backend Process** | Arka Uç Süreci | İstemci (Client) her bağlandığında `postmaster` tarafından çatallanan (fork) ve istemcinin sorgularını yürüten işletim sistemi süreci (process). İş parçacığı (thread) değildir. |
| **Background Writer (bgwriter)** | Arka Plan Yazarı | `shared_buffers` içindeki kirli (dirty) sayfaları düzenli aralıklarla diske yazarak Checkpoint anındaki I/O yükünü hafifleten süreç. |
| **Bitmap Scan** | Biteşlem Taraması | İndeksten dönen blok numaralarını bellekte bir bit haritasında birleştirip sıralı olarak diskten okuyan hibrit tarama yöntemi. |
| **Bloat** | Şişkinlik | `UPDATE` ve `DELETE` işlemleri sonrası boşalan ancak işletim sistemine geri iade edilmeyen ölü satırların diskte ve indekste yarattığı gereksiz yer kaplama. |
| **Buffer / Buffer Cache** | Tampon Bellek / Arabellek | Disk bloklarının RAM üzerinde tutulduğu bellek havuzu (`shared_buffers`). |
| **Cascading Delete** | Kademeli Silme | Bir üst tablodaki satır silindiğinde ona bağlı yabancı anahtar (`FOREIGN KEY`) içeren alt tablodaki satırların da otomatik silinmesi. |
| **Cascading Replication** | Kademeli Replikasyon | Bir Standby sunucunun, Primary yerine başka bir Standby'dan WAL verisi alarak çoğaltma yapması (ağ bant genişliği tasarrufu sağlar). |
| **Checkpoint** | Kontrol Noktası | Veritabanının disk ile bellek durumunun eşitlendiği ve sistem çökmesi durumunda toparlanmanın (crash recovery) başlayacağı güvenli nokta. |
| **Checkpointer** | Kontrol Noktası Süreci | Belirli aralıklarla (`checkpoint_timeout`) bellekteki tüm kirli verileri kalıcı diske yazan ve WAL loglarını temizleyen arka plan süreci. |
| **Cipher** | Şifreleme Algoritması | Verilerin ağ üzerinden taşınırken veya diskte saklanırken gizliliğini koruyan matematiksel şifreleme standardı (AES, RSA). |
| **Collation** | Sıralama Kuralı (Harmanlama) | Metinlerin dile özgü harf sırasına, büyük/küçük harf kurallarına ve aksan duyarlılığına göre dizilmesini belirleyen kurallar bütünü. |
| **Commit** | İşlemek / Kalıcı Kılmak | Bir transaction içinde yapılan tüm DDL/DML değişikliklerinin diske (WAL) yazılarak kalıcı ve görünür hale getirilmesi. |
| **Concurrency Control** | Eşzamanlılık Kontrolü | Çok sayıda kullanıcının aynı veriye aynı anda tutarlı bir şekilde erişmesini sağlayan mekanizma (Bkz: MVCC). |
| **Consistency** | Tutarlılık | Veritabanının her transaction öncesinde ve sonrasında tüm kısıtlara (constraints, foreign keys) harfiyen uyması durumu. |
| **Constraint** | Kısıt | Tablodaki verilerin belirli kurallara uymasını zorunlu kılan kural (`PRIMARY KEY`, `FOREIGN KEY`, `NOT NULL`, `CHECK`, `UNIQUE`, `EXCLUDE`). |
| **Cost** | Maliyet | Sorgu planlayıcının (Planner) belirli bir sorgu planı için tahmin ettiği bağıl hesaplama ve I/O yükü birimi. |
| **CTE (Common Table Expression)** | Ortak Tablo İfadesi | `WITH` cümleciğiyle tanımlanan, ana sorgu süresince geçici bir sonuç kümesi oluşturan ve özyinelemeli (recursive) olabilen SQL yapısı. |
| **Data Directory (`$PGDATA`)** | Veri Dizini | Tabloların, WAL loglarının, yapılandırma dosyalarının ve küme verilerinin fiziksel olarak depolandığı kök dizin. |
| **Database Cluster** | Veritabanı Kümesi | Tek bir PostgreSQL sunucusu (`postmaster`) tarafından yönetilen ve tek bir dosya sistemi dizininde (`$PGDATA`) saklanan veritabanları koleksiyonu. |
| **DCS (Distributed Configuration Store)** | Dağıtık Yapılandırma Deposu | Patroni gibi HA çözümlerinde küme liderini belirlemek ve split-brain'i önlemek için kullanılan konsensüs sistemi (etcd, Consul, ZooKeeper). |
| **Deadlock** | Kilitlenme / Karşılıklı Kilit | İki veya daha fazla transaction'ın birbirlerinin kilitlediği kaynakları beklemesi sonucu oluşan ve `deadlock_timeout` ile çözülen kilit döngüsü. |
| **Durability** | Dayanıklılık | Bir işlem commit edildikten sonra sistem çökse veya elektrik kesilse dahi verilerin kaybolmayacağının garanti edilmesi. |
| **Execution** | Yürütme / İcra | Ayrıştırılmış ve planlanmış bir SQL sorgu ağacının Executor motoru tarafından satır satır çalıştırılması. |
| **Execution Plan** | Yürütme Planı | Sorgu planlayıcının bir SQL cümlesini çalıştırmak için seçtiği en düşük maliyetli adımlar kümesi (`EXPLAIN ANALYZE`). |
| **Extended Query Protocol** | Genişletilmiş Sorgu Protokolü | İstemcilerin Parse, Bind, Execute adımlarını ayrı ayrı çalıştırdığı ve SQL Injection riskini ortadan kaldıran parametreli sorgu protokolü. |
| **Failover** | Yük Devretme | Birincil sunucu çöktüğünde veya ulaşılamaz olduğunda, bir Standby sunucunun otomatik veya manuel olarak yeni Primary ilan edilmesi. |
| **Fencing** | Yalıtım / İzole Etme | Çöken eski Primary sunucunun iki başlılığı (split-brain) önlemek amacıyla ağdan veya diskten izole edilmesi. |
| **Fillfactor** | Doluluk Oranı | Bir tablo veya indeks sayfasına veri eklenirken sayfanın ne kadarının doldurulacağını belirten yüzde ayarı (HOT güncellemeleri için alan bırakır). |
| **Foreign Data Wrapper (FDW)** | Yabancı Veri Sarmalayıcısı | PostgreSQL dışındaki veritabanları (MySQL, Oracle, Mongo) veya dosyalara SQL tablosu gibi erişim sağlayan SQL/MED sürücüsü. |
| **Free Space Map (FSM)** | Boş Alan Haritası | Her tablonun/indeksin yanında bulunan (`_fsm`) ve yeni eklenecek satırlar için sayfa içindeki boş yerleri hızlıca bulan harita. |
| **Heap** | Yığın (Tablo Dosyası) | Tablo satırlarının sırasız bir biçimde 8 KB'lık sayfalar halinde saklandığı ana veri dosyası. |
| **Host-Based Authentication (`pg_hba.conf`)** | Ana Makine Tabanlı Kimlik Doğrulama | Hangi istemci IP adresinin, hangi veritabanına, hangi kullanıcı adı ve hangi şifreleme yöntemiyle bağlanabileceğini belirleyen güvenlik yapılandırma dosyası. |
| **HOT (Heap-Only Tuples)** | Yalnızca Yığın Demetleri | Yapılan bir `UPDATE` işleminde indekslenen kolonlar değişmediğinde, yeni satırın aynı sayfaya yazılıp indekslerin güncellenmesine gerek bırakmayan optimizasyon. |
| **Hot Standby** | Sıcak Yedek | Replikasyon akışı alırken aynı anda istemcilerin salt okunur (SELECT) sorgular çalıştırmasına izin veren standby modu. |
| **Huge Pages** | Büyük Bellek Sayfaları | Linux çekirdeğinde varsayılan 4 KB bellek sayfaları yerine 2 MB (veya 1 GB) sayfalar kullanarak TLB önbellek kaçırmalarını önleyen bellek modu. |
| **Index-Only Scan** | Yalnızca İndeks Taraması | Aranan tüm kolonların indekste bulunduğu ve VM sayesinde heap tablosuna hiç gitmeden doğrudan indeksten cevap dönen en hızlı tarama türü. |
| **Isolation** | Bağımsızlık / Yalıtım | Eşzamanlı çalışan hareketlerin birbirlerinin ara durumlarını görmesini engelleyen seviyeler (`READ COMMITTED`, `SERIALIZABLE`). |
| **Local Memory** | Yerel Bellek | Her backend sürecine sorgu işleme için özel olarak tahsis edilen bellek alanı (`work_mem`, `temp_buffers`). |
| **Lock** | Kilit | Eşzamanlı erişimlerde veri bütünlüğünü korumak için nesneler (tablo, satır, sayfa) üzerine konulan erişim kısıtı. |
| **Logical Decoding** | Mantıksal Kod Çözme | WAL içerisindeki ikili motor kayıtlarını SQL seviyesinde INSERT/UPDATE/DELETE akışına dönüştürme işlemi. |
| **Logical Replication** | Mantıksal Replikasyon | Veritabanı nesnelerinin ve veri değişikliklerinin WAL'dan çözümlenerek SQL düzeyinde yayıncı/abone (`Publisher/Subscriber`) modeliyle aktarılması. |
| **Maintenance Work Mem** | Bakım Belleği | `VACUUM`, `CREATE INDEX`, `ALTER TABLE` gibi ağır bakım operasyonlarının kullanabileceği maksimum RAM sınırı. |
| **mTLS (Mutual TLS)** | Karşılıklı Taşıma Katmanı Güvenliği | Hem istemcinin sunucu sertifikasını doğruladığı, hem de sunucunun istemci sertifikasını (`clientcert=verify-full`) zorunlu kıldığı çift taraflı güvenli iletişim. |
| **MVCC (Multi-Version Concurrency Control)** | Çok Sürümlü Eşzamanlılık Denetimi | Satırların birden çok sürümünü (`xmin`, `xmax`) tutarak okuyucuların yazıcıları, yazıcıların da okuyucuları kilitlemesini engelleyen eşzamanlılık mekanizması. |
| **Node** | Düğüm / Uç | Bir veritabanı kümesinde yer alan bağımsız sunucu veya sanal makine. |
| **Object Identifier (OID)** | Nesne Tanımlayıcısı | Sistem kataloglarındaki tabloları, tipleri ve fonksiyonları tekil olarak numaralandıran 32-bit tamsayı. |
| **Page / Block** | Sayfa / Blok | PostgreSQL'de I/O işlemlerinin temel birimi (varsayılan: 8192 bayt / 8 KB). |
| **Parse Tree** | Ayrıştırma Ağacı | SQL metninin dilbilgisi kurallarına göre çözümlenmesiyle oluşturulan sözdizimsel ağaç yapısı. |
| **Partition Pruning** | Bölüm Eleme | Sorgu yürütülürken `WHERE` koşuluna uymayan partition tablolarının yürütme planından tamamen çıkarılması. |
| **Partitioning** | Bölümleme | Çok büyük bir tablonun belirli anahtarlara göre (Range, List, Hash) daha küçük fiziksel tablolara (`partitions`) bölünmesi. |
| **Passphrase** | Güvenlik Parolası | Özel anahtarları (Private Key) şifrelemek için kullanılan karmaşık parola cümlesi. |
| **Plan Tree** | Plan Ağacı | Sorgu iyileştiricinin (Planner) bir SQL ifadesini en düşük maliyetle yürütmek için ürettiği hiyerarşik işlem adımları. |
| **Planner / Optimizer** | Planlamacı / İyileştirici | Veritabanı istatistiklerini (`pg_statistic`) kullanarak olası yürütme yolları arasından en düşük maliyetli olanı seçen motor bileşeni. |
| **Point-in-Time Recovery (PITR)** | Zamanda Noktaya Dönüş | Temel bir yedeğin üzerine WAL kayıtlarını işleterek veritabanını geçmişteki herhangi bir saniyeye geri döndürme yeteneği. |
| **Postmaster** | Ana Yönetici Süreç | Sunucu başlatıldığında ilk çalışan, paylaşımlı belleği ayıran, portu dinleyen ve gelen her bağlantıya yeni bir backend atayan ana süreç. |
| **Primary (Master)** | Birincil Sunucu | Okuma ve yazma işlemlerini kabul eden, kümenin ana aktif veritabanı düğümü. |
| **Private Key** | Özel Anahtar | SSL/TLS şifrelemesinde sadece sunucu veya istemcinin kendisinde bulunması gereken gizli anahtar. |
| **Promote** | Yükseltme | Salt-okunur (Read-Only) moddaki bir Standby sunucunun bağımsız okuma/yazma moduna geçirilerek Primary yapılması. |
| **Publication** | Yayın | Mantıksal replikasyonda belirli tabloların veya satırların abonelere sunulmasını sağlayan kaynak nesne. |
| **Publisher** | Yayıncı | Mantıksal replikasyonda verilerini dışarıya aktaran kaynak veritabanı. |
| **Quorum** | Karar Çoğunluğu | Dağıtık bir kümede lider seçimi veya replikasyon onayı için gereken minimum anlaşma sayısı (Örn: $N/2 + 1$). |
| **Receiver (`walreceiver`)** | Alıcı Süreç | Standby sunucuda çalışan ve Primary'deki `walsender` sürecinden WAL bloklarını çeken arka plan süreci. |
| **Recovery** | Kurtarma / Toparlanma | Sistem çökmesi sonrası WAL kayıtlarının okunarak veritabanının tutarlı hale getirilmesi veya PITR ile yedekten geri dönülmesi. |
| **Relation** | İlişki | PostgreSQL'de tablo, indeks, sequence, view ve composite typeların sistem kataloğundaki genel adı (`pg_class`). |
| **Replication Slot** | Replikasyon Yuvası | Standby sunucu çevrimdışı olsa bile Primary sunucunun o Standby'ın ihtiyaç duyduğu WAL dosyalarını silmesini engelleyen garanti mekanizması. |
| **Requirepeer** | Eş Süreç Kimlik Zorunluluğu | Unix domain socket bağlantılarında istemcinin, karşısındaki **sunucu sürecinin** hangi işletim sistemi kullanıcısına ait olduğunu doğrulamasını sağlayan bağlantı parametresi. |
| **RLS (Row-Level Security)** | Satır Düzeyinde Güvenlik | Bir tablodaki satırların, oturumu açan kullanıcının yetkilerine göre filtrelenerek gizlenmesini sağlayan güvenlik mekanizması. |
| **SCRAM-SHA-256** | Güvenli Parola Doğrulama Protokolü | Parolanın ağ üzerinden asla ham veya md5 formatında geçmediği, tuzlanmış (salted) meydan okuma-yanıt tabanlı modern kimlik doğrulama standardı. |
| **Sender (`walsender`)** | Gönderici Süreç | Primary sunucuda çalışan ve WAL kayıtlarını ağ üzerinden bağlı Standby düğümlere ileten süreç. |
| **Sequential Scan (Seq Scan)** | Sıralı Tarama | Bir tablodaki tüm sayfaların baştan sona tek tek okunması (indeks kullanılmaması). |
| **Server Spoofing** | Sunucu Sahtekarlığı | Kötü niyetli bir sürecin gerçek veritabanı sunucusunun portunu veya soketini taklit ederek istemci şifrelerini çalmaya çalışması. |
| **Shared Buffers** | Paylaşımlı Tamponlar | PostgreSQL'in disk bloklarını önbelleğe almak için kullandığı ve tüm alt süreçlerin eriştiği ana RAM havuzu. |
| **Shared Memory** | Paylaşımlı Bellek | Tüm PostgreSQL süreçlerinin ortaklaşa eriştiği RAM bölgesi (`shared_buffers`, kilit tabloları, WAL tamponları). |
| **Split-Brain** | Çift Başlılık / Bölünmüş Beyin | Ağ kopması durumunda birden fazla düğümün kendisini aynı anda Primary ilan etmesi sonucu verilerin birbirinden kopması ve çatışması. |
| **Standby (Replica)** | Yedek Sunucu | Primary'den gelen WAL kayıtlarını sürekli uygulayarak eşitlenen ve sorgulamaya açık tutulabilen kopya sunucu. |
| **Streaming Replication** | Akış Replikasyonu | WAL kayıtlarının dosya bazında değil, üretildikleri anda bayt/blok düzeyinde Standby sunucuya akıtılması. |
| **Subscriber** | Abone | Mantıksal replikasyonda yayıncıdan gelen tablo değişikliklerini kendi üzerine uygulayan hedef veritabanı. |
| **Subscription** | Abonelik | Mantıksal replikasyonda uzaktaki bir yayını dinleyerek verileri yerel tablolara aktaran alıcı nesne. |
| **Superuser** | Süper Kullanıcı | Veritabanı kümesindeki tüm güvenlik kontrollerini, izinleri ve kısıtlamaları aşabilen tam yetkili rol (`postgres`). |
| **Switchover** | Planlı Geçiş / Kontrollü Görev Değişimi | Planlı bakım sırasında Primary ile Standby sunucunun veri kaybı olmadan yer değiştirmesi. |
| **Tablespace** | Tablo Alanı | Veritabanı nesnelerinin dosya sisteminde farklı disk veya dizinlerde saklanmasına olanak tanıyan depolama konumu. |
| **TOAST (The Oversized-Attribute Storage Technique)** | Aşırı Boyutlu Nitelik Depolama Tekniği | Yaklaşık 2 KB'ı aşan satırlardaki büyük alanları (text, jsonb, bytea) sıkıştıran, gerekirse parçalayıp ayrı bir tabloda saklayan mekanizma. |
| **Transaction** | İşlem / Hareket | Ya hep ya hiç prensibine dayanan, ACID özelliklerini taşıyan mantıksal birim (`BEGIN ... COMMIT / ROLLBACK`). |
| **Trigger** | Tetikleyici | Bir tabloda INSERT, UPDATE veya DELETE işlemi gerçekleştiğinde otomatik olarak çalışan PL/pgSQL fonksiyonu. |
| **Tuple / Row** | Demet / Satır | Bir tablodaki tek bir veri kaydı. MVCC gereği bir satırın güncellenmesi yeni bir tuple üretir. |
| **Vacuum** | Temizleme | MVCC sonucu oluşan ölü satırların bıraktığı boş alanları tekrar kullanılabilir hale getiren bakım komutu. |
| **View / Materialized View** | Görünüm / Somutlaştırılmış Görünüm | Bir SQL sorgusunun sanal tablo olarak saklanması; Materialized View ise sorgu sonucunun diske fiziksel bir tablo gibi yazılarak önbelleklenmesi. |
| **Visibility Map (VM)** | Görünürlük Haritası | Bir sayfadaki tüm satırların tüm aktif transaction'lar için görünür olup olmadığını belirten bit haritası (`_vm`). Index-Only Scan için kritiktir. |
| **WAL (Write-Ahead Logging)** | Önceden Yazma Günlüğü | Veri sayfaları diske yazılmadan önce, yapılan her değişikliğin sırayla yazıldığı dayanıklılık (Durability) ve kurtarma günlüğü (`pg_wal`). |
| **Walwriter** | WAL Yazarı | Bellekteki WAL tamponlarını (`wal_buffers`) düzenli aralıklarla diske yazan arka plan süreci. |
| **Window Function** | Pencere Fonksiyonu | Satırları tek bir grupta eritmeden (`GROUP BY` yapmadan), belirli bir pencere aralığı (`OVER (PARTITION BY ...)`) üzerinden kümülatif veya analitik hesaplama yapan fonksiyon. |
| **Witness Node** | Tanık Düğüm | Veri saklamayan, yalnızca küme bölünmelerinde çoğunluk oyu vermek için çalışan hafif sunucu. |
| **Work Mem** | Çalışma Belleği | `ORDER BY`, `DISTINCT`, `Hash Join` gibi sıralama ve karma işlemlerinde her sorgu işlemi için ayrılan RAM limiti. |
| **Wraparound (XID Wraparound)** | İşlem Kimliği Sarımı | 32-bit transaction ID sayacının (~2 milyar işlem) sıfırlanıp eski verilerin görünmez hale gelme tehlikesi; `VACUUM FREEZE` ile önlenir. |

> [!TIP]
> **Terminoloji Notu:** PostgreSQL belgelerinde `relation` yalnızca tabloları değil; indeksleri, sequence'ları, view'ları ve TOAST tablolarını da kapsayan genel katalog terimidir.
