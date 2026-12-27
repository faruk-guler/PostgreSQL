# Capstone 1: FinTech Cüzdan (Wallet) Mimarisi

> **Bölüm Kapsamı:** Sıfır hata, bakiye kaybı olmayan (Zero-Loss) uçtan uca ödeme/cüzdan (Ledger) veritabanı mimarisinin tasarımı, İzolasyon seviyeleri ve Idempotency.

---

Finansal (FinTech) sistemlerde veritabanı tasarlamak sıradan bir web sitesine benzemez. Kullanıcının bakiyesinin aynı saniyede 10 kere çekilmeye (Race Condition) karşı dirençli olması, giden paranın mutlaka bir yere girdiğinin çift taraflı (Double-Entry) kanıtlanması gerekir.

## 1. Veri Modelleme (Double-Entry Ledger)

Bakiyeyi sadece `users` tablosunda bir `balance` sütununda tutmak yanlıştır. Veritabanında bir "Muhasebe Defteri" (Ledger) tutulmalıdır. Giren para +, çıkan para - olarak ayrı satırlara yazılır. Toplam bakiye bu satırların toplamıdır.

```sql
CREATE TABLE accounts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    currency VARCHAR(3) NOT NULL DEFAULT 'TRY',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE transactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES accounts(id),
    amount NUMERIC(15, 2) NOT NULL CHECK (amount <> 0), -- Çıkan para eksi, giren artı
    reference_id VARCHAR(100) NOT NULL, -- Idempotency Key!
    type VARCHAR(50) NOT NULL, -- 'DEPOSIT', 'WITHDRAWAL', 'TRANSFER_OUT', 'TRANSFER_IN'
    created_at TIMESTAMPTZ DEFAULT NOW(),
    -- Bir transferin iki bacağı aynı referansı paylaşır; aynı hesaba aynı referans iki kez işlenemez
    UNIQUE (reference_id, account_id)
);

CREATE INDEX idx_transactions_account ON transactions (account_id);
```

### Idempotency (Tekrarlanabilirlik) Anahtarı
Kullanıcı ödeme yap butonuna 5 kere basarsa, parası 5 kere mi düşecek? Hayır. `(reference_id, account_id)` üzerindeki `UNIQUE` constraint sayesinde aynı sipariş numarası/referans ile aynı hesaba gelen ikinci insert işlemi `unique_violation` (Hata 23505) fırlatarak işlemi reddeder.

## 2. Para Transferi Fonksiyonu (Race Condition Önleme)

A kullanıcısından B kullanıcısına 100 TL gönderirken "Race Condition"ı (aynı anda parasını çekme) engellemenin 2 yolu vardır.

### Yöntem 1: Row-Level Lock (Satır Kilidi)
`FOR UPDATE`, `sum()` gibi toplama fonksiyonlarıyla birlikte kullanılamaz. Üstelik hareket satırlarını kilitlemek, o sırada eklenen **yeni** hareketleri durdurmaz. Bu yüzden önce `accounts` tablosundaki hesap satırları kilitlenir, bakiye ondan sonra okunur:

```sql
CREATE OR REPLACE FUNCTION transfer_yap(
    p_gonderen UUID, p_alan UUID, p_tutar NUMERIC, p_referans TEXT
) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_hesap_sayisi INT;
    v_para_birimi_sayisi INT;
    v_bakiye NUMERIC;
BEGIN
    IF p_tutar IS NULL OR p_tutar <= 0 OR p_gonderen = p_alan THEN
        RAISE EXCEPTION 'Geçersiz transfer';
    END IF;

    -- 1. İki hesabı da HER ZAMAN aynı sırayla (id) kilitle: karşılıklı transferlerde deadlock olmaz
    PERFORM 1 FROM accounts
    WHERE id IN (p_gonderen, p_alan)
    ORDER BY id
    FOR UPDATE;

    SELECT count(*), count(DISTINCT currency)
    INTO v_hesap_sayisi, v_para_birimi_sayisi
    FROM accounts WHERE id IN (p_gonderen, p_alan);

    IF v_hesap_sayisi <> 2 OR v_para_birimi_sayisi <> 1 THEN
        RAISE EXCEPTION 'Hesap bulunamadı veya para birimleri farklı';
    END IF;

    -- 2. Bakiyeyi kilit alındıktan SONRA oku
    SELECT coalesce(sum(amount), 0) INTO v_bakiye
    FROM transactions WHERE account_id = p_gonderen;

    IF v_bakiye < p_tutar THEN
        RAISE EXCEPTION 'Yetersiz bakiye';
    END IF;

    -- 3. İki bacağı birlikte yaz: biri başarısız olursa ikisi de geri alınır
    INSERT INTO transactions (account_id, amount, reference_id, type)
    VALUES (p_gonderen, -p_tutar, p_referans, 'TRANSFER_OUT'),
           (p_alan,      p_tutar, p_referans, 'TRANSFER_IN');
END;
$$;

SELECT transfer_yap('A_HESAP_UUID', 'B_HESAP_UUID', 100, 'ref_123');
```

> [!IMPORTANT]
> Bu yöntem varsayılan `READ COMMITTED` seviyesi içindir ve bakiye düşüren **her** işlemin (para çekme dahil) önce hesap satırını kilitlemesini gerektirir. Uygulamaya `transactions` tablosunda doğrudan `INSERT` yetkisi vermeyip yalnızca bu tür fonksiyonları açmak bu kuralı garanti eder.

### Yöntem 2: Serializable İzolasyon Seviyesi
Kilit yönetimi ile uğraşmak istemiyorsanız (çünkü deadlock riski yüksektir), veritabanına "Sanki dünyada bu işlemden başka hiçbir işlem o an yapılmıyormuş gibi davran" diyebilirsiniz.

```sql
BEGIN ISOLATION LEVEL SERIALIZABLE;

-- Bakiyeyi hesapla
SELECT sum(amount) FROM transactions WHERE account_id = 'A_ID';
-- (Uygulama katmanında kontrol et, bakiye yetiyorsa yaz)

INSERT INTO transactions ...
INSERT INTO transactions ...

COMMIT;
```
*Not: Serializable seviyesinde iki işlem aynı anda bakiyeyi etkileyecek okuma/yazma yaparsa PostgreSQL "Serialization Failure" (Hata 40001) fırlatır. Uygulamanızın bu hatayı yakalayıp (Catch) işlemi kısa ve rastgele bir bekleme sonrası baştan tekrar etmesi (Retry) gerekir.*

## 3. Performans İçin Bakiye Cache Tablosu

Milyonlarca transaction olduğunda `SUM(amount)` yapmak sistemi yorar (Tablo boyutu büyüdükçe yavaşlar).
Sisteme (denormalize) bir `account_balances` tablosu eklenir. Ancak bu tablo sadece bir Trigger veya dikkatli bir Transaction ile `transactions` tablosuyla eşzamanlı (Atomic) güncellenir.

```sql
CREATE TABLE account_balances (
    account_id UUID PRIMARY KEY REFERENCES accounts(id),
    current_balance NUMERIC(15, 2) NOT NULL DEFAULT 0 CHECK (current_balance >= 0),
    version BIGINT NOT NULL DEFAULT 1 -- Optimistic Locking için
);
```

**`CHECK (current_balance >= 0)`** constraint'i, veritabanı düzeyindeki son kaledir. Kodunuz hata yapsa bile, eksi bakiyeye düşüren bir UPDATE işlemi bu kısıtlamaya çarpar ve geri alınır (Rollback).
