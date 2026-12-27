# Özel Yetenekler (Specialty Features)

> **Bölüm Kapsamı:** LISTEN/NOTIFY Olay Tabanlı Mesajlaşma ve JIT (Just-In-Time) Derleme

---

Bu modülde, PostgreSQL'in sıklıkla bilinmeyen ama belirli mimari senaryolar için kritik öneme sahip olan ileri düzey yetenekleri ele alınmaktadır.

## 1. LISTEN/NOTIFY: Event-Driven Programming

PostgreSQL, bir Pub-Sub (Publisher-Subscriber) mesajlaşma sistemi sağlar. Bu özellik, uygulamaların veritabanındaki olaylara **gerçek zamanlı** tepki vermesini sağlar.

### Kullanım Senaryosu

Bir e-ticaret sitenizde sipariş durumu değiştiğinde, frontend'in anında bildirim alması gerekiyorsa, polling (sürekli veritabanını sorgulamak) yerine LISTEN/NOTIFY kullanabilirsiniz.

### Basit Örnek

**Session 1 (Listener):**

```sql
LISTEN siparis_guncelleme;

-- Artık bu session, "siparis_guncelleme" kanalındaki mesajları dinliyor.
-- psql gelen mesajı hemen değil, siz bir sonraki komutu çalıştırınca gösterir.
```

**Session 2 (Publisher):**

```sql
-- Bir sipariş durumu değiştiğinde:
UPDATE orders SET status = 'shipped' WHERE id = 123;

-- Diğer uygulamalara bildir:
NOTIFY siparis_guncelleme, '{"order_id": 123, "status": "shipped"}';
```

### Uygulama Kodu ile Kullanım (Python)

```python
import psycopg  # psycopg 3

# autocommit şart: açık transaction içinde bildirimler teslim edilmez
with psycopg.connect("dbname=mydb", autocommit=True) as conn:
    conn.execute("LISTEN siparis_guncelleme")
    print("Olaylar bekleniyor...")

    # notifies() bağlantı açık kaldıkça bekleyen bir üreteçtir (generator)
    for notify in conn.notifies():
        print(f"Olay alındı: {notify.payload}")
```

> [!TIP]
> NOTIFY mesajları transaction içinde gönderilirse, COMMIT edilene kadar gönderilmez. Bu, veri tutarlılığını sağlar.

> [!WARNING]
> - Mesaj **saklanmaz**: o an dinlemeyen istemci onu hiç görmez. Kaybolmaması gereken işler için kuyruk tablosu kullanın.
> - İçerik 8000 bayttan kısa olmalıdır; büyük veri yerine satırın `id` değerini gönderin.
> - PgBouncer transaction modunda `LISTEN` çalışmaz.

---

## 2. JIT Compilation (Just-In-Time)

PostgreSQL 11 ile gelen JIT, sorgu çalıştırma sırasında makine kodunu dinamik olarak derler. Karmaşık ifadeler (expressions) ve büyük veri setlerinde sorguyu hızlandırabilir; kısa sorgularda ise derleme süresi yüzünden yavaşlatabilir.

### Kontrol ve Aktifleştirme

```sql
-- JIT etkin mi?
SHOW jit;

-- PG 12-18'de varsayılan açık, PG 19'da kapalıdır. Açıkken bile eşikler yüksektir:
SHOW jit_above_cost;        -- 100000 (maliyeti bu değeri aşan sorgu)
SHOW jit_inline_above_cost; -- 500000
```

### JIT Kullanımını İzleme

```sql
EXPLAIN (ANALYZE, VERBOSE) 
SELECT sum(price * quantity) 
FROM large_table 
WHERE category = 'electronics';

-- Çıktıda "JIT:" bloğu görünürse kullanıldı demektir.
```

### JIT için Ön Koşullar

- LLVM kurulu olmalı (Çoğu modern dağıtımda varsayılan).
- Büyük veri setleri ve hesaplama yoğun sorgular için faydalıdır.

---

## 3. Özet

- **LISTEN/NOTIFY:** Event-driven architecture desteği.
- **JIT:** Ağır analitik sorgular için; etkisini `EXPLAIN ANALYZE` ile ölçmeden açmayın.
