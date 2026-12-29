/* ============================================================
   CREATE_TRIGGERS.sql
   Тригери для складних бізнес-правил
   Зміни порівняно з першою версією:
   - TR_MovieOrders_CheckActiveSubscriber: правило залежить від ДАТИ замовлення,
     тому історичні дані проходять перевірку; ROLLBACK виконується ДО THROW
   - TR_Payments_UpdateInvoice: без Balance; перевірка власника рахунку
     та перевищення суми рахунку
   - TR_Subscribers_StatusSync: дата відключення каналів = TerminationDate
   ============================================================ */
USE CableTV_OLTP;
GO

-- 1. Правила для замовлення фільму:
--    а) не раніше дати договору;
--    б) не пізніше дати розірвання договору;
--    в) нові (поточні) замовлення дозволені лише абонентам зі статусом Active.
CREATE OR ALTER TRIGGER dbo.TR_MovieOrders_CheckActiveSubscriber
ON dbo.MovieOrders
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1
        FROM inserted i
        INNER JOIN dbo.Subscribers s ON s.SubscriberID = i.SubscriberID
        WHERE CAST(i.OrderDateTime AS DATE) < s.ContractDate
           OR (s.TerminationDate IS NOT NULL AND CAST(i.OrderDateTime AS DATE) > s.TerminationDate)
           OR (s.AccountStatus IN ('Suspended', 'Disconnected')
               AND i.OrderDateTime >= DATEADD(DAY, -1, SYSDATETIME()))
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50001, N'Порушення бізнес-правила: замовлення фільму поза періодом дії договору або для неактивного абонента.', 1;
    END
END;
GO

-- 2. Платіж: перевірки та автоматичне оновлення рахунку
CREATE OR ALTER TRIGGER dbo.TR_Payments_UpdateInvoice
ON dbo.Payments
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    -- а) платіж має належати власнику рахунку
    IF EXISTS (
        SELECT 1
        FROM inserted i
        INNER JOIN dbo.Invoices inv ON inv.InvoiceID = i.InvoiceID
        WHERE inv.SubscriberID <> i.SubscriberID
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50003, N'Платіж вказує на рахунок іншого абонента.', 1;
    END

    -- б) сума платежів не може перевищувати суму рахунку
    IF EXISTS (
        SELECT 1
        FROM (SELECT InvoiceID, SUM(Amount) AS AddedAmount
              FROM inserted
              GROUP BY InvoiceID) ps
        INNER JOIN dbo.Invoices inv ON inv.InvoiceID = ps.InvoiceID
        WHERE inv.PaidAmount + ps.AddedAmount > inv.TotalAmount
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50004, N'Сума платежів перевищує суму рахунку.', 1;
    END

    -- в) оновлення оплаченої суми та статусу рахунку
    ;WITH PaymentSums AS (
        SELECT InvoiceID, SUM(Amount) AS AddedAmount
        FROM inserted
        GROUP BY InvoiceID
    )
    UPDATE inv
    SET inv.PaidAmount = inv.PaidAmount + ps.AddedAmount,
        inv.InvoiceStatus = CASE
            WHEN inv.PaidAmount + ps.AddedAmount >= inv.TotalAmount THEN 'Paid'
            WHEN inv.PaidAmount + ps.AddedAmount > 0                THEN 'PartiallyPaid'
            ELSE inv.InvoiceStatus
        END
    FROM dbo.Invoices inv
    INNER JOIN PaymentSums ps ON ps.InvoiceID = inv.InvoiceID;
END;
GO

-- 3. Розірвання договору: фіксація дати та відключення активних каналів.
--    Статус Suspended тригер не обробляє (тимчасове призупинення, канали зберігаються).
CREATE OR ALTER TRIGGER dbo.TR_Subscribers_StatusSync
ON dbo.Subscribers
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT UPDATE(AccountStatus) RETURN;

    -- Дата розірвання, якщо її не вказали вручну
    UPDATE sub
    SET sub.TerminationDate = ISNULL(sub.TerminationDate, CAST(GETDATE() AS DATE))
    FROM dbo.Subscribers sub
    INNER JOIN inserted i ON i.SubscriberID = sub.SubscriberID
    INNER JOIN deleted  d ON d.SubscriberID = sub.SubscriberID
    WHERE i.AccountStatus = 'Disconnected'
      AND d.AccountStatus <> 'Disconnected';

    -- Відключення активних каналів тією ж датою, що й договір
    UPDATE sc
    SET sc.SubscriptionStatus = 'Cancelled',
        sc.DisconnectedDate   = CASE WHEN sub.TerminationDate < sc.ConnectedDate
                                     THEN sc.ConnectedDate
                                     ELSE sub.TerminationDate END
    FROM dbo.SubscriberChannels sc
    INNER JOIN inserted i   ON i.SubscriberID = sc.SubscriberID
    INNER JOIN deleted  d   ON d.SubscriberID = sc.SubscriberID
    INNER JOIN dbo.Subscribers sub ON sub.SubscriberID = sc.SubscriberID
    WHERE i.AccountStatus = 'Disconnected'
      AND d.AccountStatus <> 'Disconnected'
      AND sc.SubscriptionStatus = 'Active';
END;
GO