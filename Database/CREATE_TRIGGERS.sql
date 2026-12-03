USE CableTV_OLTP;
GO

-- 1. Тригер перевірки статусу абонента при замовленні кінофільму
CREATE OR ALTER TRIGGER dbo.TR_MovieOrders_CheckActiveSubscriber
ON dbo.MovieOrders
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1
        FROM inserted i
        INNER JOIN dbo.Subscribers s ON i.SubscriberID = s.SubscriberID
        WHERE s.AccountStatus <> 'Active'
    )
    BEGIN
        ;THROW 50001, N'Помилка бізнес-правила: замовлення фільмів дозволено лише абонентам зі статусом Active.', 1;
        ROLLBACK TRANSACTION;
        RETURN;
    END
END;
GO

-- 2. Тригер автоматичного оновлення рахунку та балансу абонента при надходженні платежу
CREATE OR ALTER TRIGGER dbo.TR_Payments_UpdateInvoiceAndBalance
ON dbo.Payments
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    -- Агрегуємо суми платежів по кожному рахунку
    ;WITH PaymentSums AS (
        SELECT InvoiceID, SUM(Amount) AS AddedAmount
        FROM inserted
        GROUP BY InvoiceID
    )
    UPDATE inv
    SET 
        inv.PaidAmount = inv.PaidAmount + ps.AddedAmount,
        inv.InvoiceStatus = CASE 
            WHEN (inv.PaidAmount + ps.AddedAmount) >= inv.TotalAmount THEN 'Paid'
            WHEN (inv.PaidAmount + ps.AddedAmount) > 0 THEN 'PartiallyPaid'
            ELSE inv.InvoiceStatus
        END
    FROM dbo.Invoices inv
    INNER JOIN PaymentSums ps ON inv.InvoiceID = ps.InvoiceID;

    -- Оновлюємо баланс абонента
    ;WITH SubscriberPayments AS (
        SELECT SubscriberID, SUM(Amount) AS PaidSum
        FROM inserted
        GROUP BY SubscriberID
    )
    UPDATE sub
    SET sub.Balance = sub.Balance + sp.PaidSum
    FROM dbo.Subscribers sub
    INNER JOIN SubscriberPayments sp ON sub.SubscriberID = sp.SubscriberID;
END;
GO

-- 3. Тригер синхронізації при розірванні договору з абонентом
CREATE OR ALTER TRIGGER dbo.TR_Subscribers_StatusSync
ON dbo.Subscribers
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(AccountStatus)
    BEGIN
        -- Фіксуємо дату розірвання договору, якщо її не вказали вручну
        UPDATE sub
        SET sub.TerminationDate = ISNULL(sub.TerminationDate, CAST(GETDATE() AS DATE))
        FROM dbo.Subscribers sub
        INNER JOIN inserted i ON sub.SubscriberID = i.SubscriberID
        INNER JOIN deleted d ON sub.SubscriberID = d.SubscriberID
        WHERE i.AccountStatus = 'Disconnected' AND d.AccountStatus <> 'Disconnected';

        -- Автоматично відключаємо всі активні канали абонента
        UPDATE sc
        SET 
            sc.SubscriptionStatus = 'Cancelled',
            sc.DisconnectedDate = CAST(GETDATE() AS DATE)
        FROM dbo.SubscriberChannels sc
        INNER JOIN inserted i ON sc.SubscriberID = i.SubscriberID
        WHERE i.AccountStatus = 'Disconnected' AND sc.SubscriptionStatus = 'Active';
    END
END;
GO