# Uygulama Geliştirme Best Practice'leri (App Development)

> **Bölüm Kapsamı:** Python (psycopg 3), Go (pgx), Node.js (node-postgres), Java (HikariCP), Pipeline Modu, Prepared Statements ve Plan Caching

---

## 1. Altın Kurallar

1. **Asla her istekte yeni bağlantı açıp kapatma.** Connection Pool kullan.
2. **ORM'lere körü körüne güvenme.** N+1 sorgu sorununa dikkat et.
3. **İş mantığını transaction içine hapset.** "Yarım kalan" işlemler veriyi bozar.
4. **Hataları doğru yakala.** "Serialization Failure" (40001) hatasında işlemi yeniden dene (Retry).

---

## 2. Python ile Bağlantı (psycopg 3)

Modern Python projelerinde `psycopg2` yerine yeni nesil `psycopg` (v3) kullanılmalıdır.

### psycopg 3 Kurulumu

```bash
pip install "psycopg[binary,pool]"
```

### Connection Pool Örneği

```python
import random
import time
from psycopg import errors
from psycopg_pool import ConnectionPool

# Pool'u uygulama başlarken bir kere oluştur
pool = ConnectionPool(
    conninfo="postgresql://user:pass@localhost/mydb",
    min_size=4,
    max_size=20
)

class YetersizBakiye(Exception):
    pass

MAKS_DENEME = 5

def transfer_funds(from_id, to_id, amount):
    if amount <= 0:
        raise ValueError("Tutar pozitif olmalı")

    for deneme in range(1, MAKS_DENEME + 1):
        try:
            with pool.connection() as conn, conn.transaction():
                # İki hesabı hep aynı sırada kilitle: deadlock olasılığını azaltır
                conn.execute(
                    "SELECT id FROM accounts WHERE id = ANY(%s) ORDER BY id FOR UPDATE",
                    ([from_id, to_id],)
                )
                # Bakiye yetersizse hiçbir satır güncellenmez
                cekilen = conn.execute(
                    "UPDATE accounts SET balance = balance - %s "
                    "WHERE id = %s AND balance >= %s",
                    (amount, from_id, amount)
                )
                if cekilen.rowcount != 1:
                    raise YetersizBakiye(from_id)

                yatan = conn.execute(
                    "UPDATE accounts SET balance = balance + %s WHERE id = %s",
                    (amount, to_id)
                )
                if yatan.rowcount != 1:
                    raise LookupError(f"Hesap yok: {to_id}")
            return

        except (errors.SerializationFailure, errors.DeadlockDetected):
            # 40001 ve 40P01: transaction geri alındı, baştan denenebilir
            if deneme == MAKS_DENEME:
                raise
            time.sleep(0.05 * 2 ** deneme * random.random())
```

- `conn.transaction()` içinden hata fırlarsa işlem geri alınır. Diğer hatalar **yutulmaz**, çağırana gider.
- `40001` yalnızca `REPEATABLE READ` ve `SERIALIZABLE` seviyelerinde görülür; `40P01` (deadlock) her seviyede olabilir.

---

## 3. Go ile Bağlantı (pgx v5)

Go dünyasında standart sürücü `lib/pq` değil, performans canavarı **`pgx`**'tir.

### pgx v5 Kurulumu

```bash
go get github.com/jackc/pgx/v5
```

### Batch Insert (Toplu Kayıt)

Tek tek `INSERT` yapmak yerine `CopyFrom` kullanarak saniyede on binlerce kayıt atabilirsiniz.

```go
package main

import (
 "context"
 "github.com/jackc/pgx/v5"
 "github.com/jackc/pgx/v5/pgxpool"
)

func main() {
 dbpool, err := pgxpool.New(context.Background(), "postgres://user:pass@localhost/mydb")
 if err != nil {
  panic(err)
 }
 defer dbpool.Close()

 rows := [][]interface{}{
  {"Ahmet", 25},
  {"Ayşe", 30},
  {"Mehmet", 22},
 }

 // COPY protokolü ile ultra hızlı insert
 copyCount, err := dbpool.CopyFrom(
  context.Background(),
  pgx.Identifier{"users"},
  []string{"name", "age"},
  pgx.CopyFromRows(rows),
 )
    
    if err != nil {
        panic(err)
    }
    println("Eklenen kayıt:", copyCount)
}
```

---

## 4. Node.js ve Java

### Node.js (node-postgres)

```bash
npm install pg
```

```javascript
import pg from 'pg';

const pool = new pg.Pool({
  connectionString: process.env.DATABASE_URL,
  max: 20,
  connectionTimeoutMillis: 5000,
});

// Boştaki bağlantı koparsa süreç çökmesin
pool.on('error', (err) => console.error('Havuz hatası:', err.message));

// Tek sorgu: havuz bağlantıyı kendisi alır ve bırakır
const { rows } = await pool.query('SELECT id, email FROM users WHERE id = $1', [42]);

// Transaction: tüm sorgular AYNI client üzerinden gitmeli
const client = await pool.connect();
try {
  await client.query('BEGIN');
  await client.query('UPDATE accounts SET balance = balance - $1 WHERE id = $2', [100, 1]);
  await client.query('UPDATE accounts SET balance = balance + $1 WHERE id = $2', [100, 2]);
  await client.query('COMMIT');
} catch (err) {
  await client.query('ROLLBACK');
  throw err;
} finally {
  client.release();
}
```

> [!NOTE]
> `BIGINT` ve `NUMERIC` değerler JavaScript'te **metin** olarak gelir; `number` tipi bu değerleri kayıpsız tutamaz.

### Java (JDBC + HikariCP)

```java
HikariConfig config = new HikariConfig();
config.setJdbcUrl("jdbc:postgresql://localhost:5432/mydb?reWriteBatchedInserts=true");
config.setUsername("app_user");
config.setPassword(System.getenv("DB_PASSWORD"));
config.setMaximumPoolSize(20);
HikariDataSource ds = new HikariDataSource(config);

try (Connection conn = ds.getConnection()) {
    conn.setAutoCommit(false);
    try (PreparedStatement ps = conn.prepareStatement(
            "INSERT INTO users (name, age) VALUES (?, ?)")) {
        for (User u : users) {
            ps.setString(1, u.name());
            ps.setInt(2, u.age());
            ps.addBatch();
        }
        ps.executeBatch();
        conn.commit();
    } catch (SQLException e) {
        conn.rollback();
        throw e;
    }
}
```

> [!TIP]
> JDBC büyük sonuçları varsayılan olarak tümüyle belleğe alır. Parça parça okumak için `setAutoCommit(false)` ile birlikte `ps.setFetchSize(1000)` kullanın.

---

## 5. Pipeline Mode (v14+)

İstemci-Sunucu arasındaki "Git-Gel" (Round-Trip) süresini düşürmek için Pipeline modu kullanılır. Çok sayıda küçük sorgu için `AsyncIO` benzeri bir hız sağlar.

**Senaryo:** 5 farklı tablodan, birbirine bağımlı olmayan veriler çekeceksiniz.

```python
# Psycopg 3 Pipeline Örneği
with conn.pipeline():
    # Her sorgu için ayrı cursor: conn.execute() yeni bir cursor döndürür
    c1 = conn.execute("SELECT count(*) FROM users")
    c2 = conn.execute("SELECT count(*) FROM orders")
    c3 = conn.execute("SELECT count(*) FROM products")

# Sorgular art arda gönderildi, aralarında cevap beklenmedi
print(c1.fetchone(), c2.fetchone(), c3.fetchone())
```

---

## 6. Prepared Statements (Hazırlanmış Sorgular)

SQL Injection'dan korunmanın ve performansı artırmanın yoludur. Sorgu planı (Query Plan) önbelleğe alınır.

Yanlış:

```python
# GÜVENSİZ VE YAVAŞ
cur.execute(f"SELECT * FROM users WHERE id = {user_id}")
```

Doğru:

```python
# GÜVENLİ VE HIZLI
cur.execute("SELECT * FROM users WHERE id = %s", (user_id,))
```

### Plan Caching & Invalidation (Önbellek ve Geçersiz Kılma)

PostgreSQL'de bir Prepared Statement çalıştırıldığında iki tip plan üretilir:
1. **Custom Plan (Özel Plan):** Parametrenin gerçek değerine göre optimize edilir.
2. **Generic Plan (Genel Plan):** Parametreden bağımsız, genel bir plandır.

PostgreSQL varsayılan olarak ilk 5 çalıştırmada her defasında **Custom Plan** üretir. 5. çalıştırmadan sonra generic planın ortalama maliyeti, custom planların maliyetinden daha ucuz veya eşitse PostgreSQL **Generic Plan**'a kilitlenir ve tekrar planlama maliyetinden tasarruf eder.

```sql
-- Gerekirse session bazında davranış kontrol edilebilir:
-- auto (varsayılan) | force_custom_plan | force_generic_plan
SET plan_cache_mode = 'auto';
```

> [!NOTE]
> **Automatic Invalidation:** Eğer tablonun şeması değişirse (`ALTER TABLE`), indeks eklenir/silinirse veya `ANALYZE` sonucu istatistikler köklü biçimde güncellenirse, PostgreSQL önbelleğe aldığı planları otomatik olarak geçersiz kılar (invalidate eder) ve sorguyu yeniden planlar.

### Server-Side Prepare

Eğer aynı sorguyu oturum boyunca defalarca çalıştıracaksanız, doğrudan PostgreSQL tarafında prepare edebilirsiniz:

```sql
PREPARE get_user (int) AS SELECT * FROM users WHERE id = $1;

-- Defalarca çağır
EXECUTE get_user(101);
EXECUTE get_user(102);
```

Çoğu modern sürücü (driver) bunu sizin yerinize otomatik yapar.

---

## 7. Hata Kodları

Uygulamanız şu SQLSTATE kodlarını özel olarak ele almalıdır:

| Kod | Anlamı | Aksiyon |
| :---- | :------- | :-------- |
| **40001** | `serialization_failure` | Transaction'ı baştan başlat (Retry). |
| **40P01** | `deadlock_detected` | Transaction'ı baştan başlat. |
| **57014** | `query_canceled` | Timeout yedin. Sorgunu optimize et. |
| **23505** | `unique_violation` | Bu veri zaten var. Kullanıcıya bildir. |
| **08\*** | `connection_exception` | Bağlantı koptu. Pool'u yenile. |
