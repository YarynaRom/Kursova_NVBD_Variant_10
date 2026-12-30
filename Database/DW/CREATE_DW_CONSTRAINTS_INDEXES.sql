/* ============================================================
   CREATE_DW_CONSTRAINTS_INDEXES.sql
   Зовнішні ключі, CHECK-обмеження та індекси сховища CableTV_DW
   Запускати після CREATE_DW_TABLES.sql (до завантаження даних).
   ============================================================ */
USE CableTV_DW;
GO

/* ===================== CHECK-обмеження ===================== */

ALTER TABLE dbo.DimSubscriber ADD
    CONSTRAINT CK_DimSubscriber_Status  CHECK (AccountStatus IN ('Active', 'Suspended', 'Disconnected', 'Unknown')),
    CONSTRAINT CK_DimSubscriber_Valid   CHECK (ValidFrom < ValidTo),
    -- IsCurrent = 1 тільки у версії з відкритим ValidTo
    CONSTRAINT CK_DimSubscriber_Current CHECK ((IsCurrent = 1 AND ValidTo = '9999-12-31')
                                            OR (IsCurrent = 0 AND ValidTo <  '9999-12-31'));
GO

ALTER TABLE dbo.DimChannel ADD
    CONSTRAINT CK_DimChannel_Resolution CHECK (Resolution IN ('SD', 'HD', '4K', 'N/A')),
    CONSTRAINT CK_DimChannel_Price      CHECK (MonthlyPrice >= 0 AND GroupBasePrice >= 0);
GO

ALTER TABLE dbo.DimMovie ADD
    CONSTRAINT CK_DimMovie_AgeRating CHECK (AgeRating IN ('0+', '6+', '12+', '16+', '18+', 'N/A')),
    CONSTRAINT CK_DimMovie_IMDb      CHECK (IMDbRating BETWEEN 0.0 AND 10.0),
    CONSTRAINT CK_DimMovie_Price     CHECK (RentalPrice >= 0);
GO

ALTER TABLE dbo.DimEventType ADD
    CONSTRAINT CK_DimEventType_Direction CHECK (Direction IN (-1, 1));
GO

ALTER TABLE dbo.FactMovieOrders ADD
    CONSTRAINT CK_FactOrders_Amounts  CHECK (ListPrice >= 0 AND PriceCharged >= 0 AND NetRevenue >= 0),
    CONSTRAINT CK_FactOrders_Progress CHECK (WatchProgressPercent BETWEEN 0 AND 100),
    CONSTRAINT CK_FactOrders_Count    CHECK (OrdersCount = 1);
GO

ALTER TABLE dbo.FactInvoices ADD
    CONSTRAINT CK_FactInvoices_Amounts CHECK (ChannelsAmount >= 0 AND MoviesAmount >= 0 AND PaidAmount >= 0),
    CONSTRAINT CK_FactInvoices_Total   CHECK (TotalAmount = ChannelsAmount + MoviesAmount),
    CONSTRAINT CK_FactInvoices_Paid    CHECK (PaidAmount <= TotalAmount),
    CONSTRAINT CK_FactInvoices_Debt    CHECK (DebtAmount = TotalAmount - PaidAmount),
    CONSTRAINT CK_FactInvoices_Count   CHECK (InvoicesCount = 1);
GO

ALTER TABLE dbo.FactPayments ADD
    CONSTRAINT CK_FactPayments_Amount CHECK (Amount > 0),
    CONSTRAINT CK_FactPayments_Days   CHECK (DaysFromIssue >= 0),
    CONSTRAINT CK_FactPayments_Count  CHECK (PaymentsCount = 1);
GO

ALTER TABLE dbo.FactSubscriptionEvents ADD
    CONSTRAINT CK_FactSubEv_Type  CHECK (EventTypeKey IN (1, 2)),
    -- знак приросту завжди відповідає типу події
    CONSTRAINT CK_FactSubEv_Delta CHECK ((EventTypeKey = 1 AND ConnectionDelta =  1)
                                      OR (EventTypeKey = 2 AND ConnectionDelta = -1)),
    CONSTRAINT CK_FactSubEv_Price CHECK (MonthlyPrice >= 0),
    CONSTRAINT CK_FactSubEv_Days  CHECK (ActiveDays >= 0);
GO

ALTER TABLE dbo.FactSubscriberEvents ADD
    CONSTRAINT CK_FactSubscriberEv_Type  CHECK (EventTypeKey IN (3, 4)),
    CONSTRAINT CK_FactSubscriberEv_Delta CHECK ((EventTypeKey = 3 AND SubscriberDelta =  1)
                                             OR (EventTypeKey = 4 AND SubscriberDelta = -1));
GO

/* ===================== ЗОВНІШНІ КЛЮЧІ ===================== */

ALTER TABLE dbo.FactMovieOrders ADD
    CONSTRAINT FK_FactOrders_Date   FOREIGN KEY (OrderDateKey)   REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactOrders_Time   FOREIGN KEY (OrderTimeKey)   REFERENCES dbo.DimTime (TimeKey),
    CONSTRAINT FK_FactOrders_Subscr FOREIGN KEY (SubscriberKey)  REFERENCES dbo.DimSubscriber (SubscriberKey),
    CONSTRAINT FK_FactOrders_Movie  FOREIGN KEY (MovieKey)       REFERENCES dbo.DimMovie (MovieKey),
    CONSTRAINT FK_FactOrders_Status FOREIGN KEY (OrderStatusKey) REFERENCES dbo.DimOrderStatus (OrderStatusKey);
GO

ALTER TABLE dbo.FactInvoices ADD
    CONSTRAINT FK_FactInvoices_Billing FOREIGN KEY (BillingMonthKey)  REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactInvoices_Issue   FOREIGN KEY (IssueDateKey)     REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactInvoices_Due     FOREIGN KEY (DueDateKey)       REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactInvoices_Subscr  FOREIGN KEY (SubscriberKey)    REFERENCES dbo.DimSubscriber (SubscriberKey),
    CONSTRAINT FK_FactInvoices_Status  FOREIGN KEY (InvoiceStatusKey) REFERENCES dbo.DimInvoiceStatus (InvoiceStatusKey);
GO

ALTER TABLE dbo.FactPayments ADD
    CONSTRAINT FK_FactPayments_Date    FOREIGN KEY (PaymentDateKey)   REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactPayments_Time    FOREIGN KEY (PaymentTimeKey)   REFERENCES dbo.DimTime (TimeKey),
    CONSTRAINT FK_FactPayments_Billing FOREIGN KEY (BillingMonthKey)  REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactPayments_Subscr  FOREIGN KEY (SubscriberKey)    REFERENCES dbo.DimSubscriber (SubscriberKey),
    CONSTRAINT FK_FactPayments_Method  FOREIGN KEY (PaymentMethodKey) REFERENCES dbo.DimPaymentMethod (PaymentMethodKey);
GO

ALTER TABLE dbo.FactSubscriptionEvents ADD
    CONSTRAINT FK_FactSubEv_Type    FOREIGN KEY (EventTypeKey)  REFERENCES dbo.DimEventType (EventTypeKey),
    CONSTRAINT FK_FactSubEv_Date    FOREIGN KEY (EventDateKey)  REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactSubEv_Subscr  FOREIGN KEY (SubscriberKey) REFERENCES dbo.DimSubscriber (SubscriberKey),
    CONSTRAINT FK_FactSubEv_Channel FOREIGN KEY (ChannelKey)    REFERENCES dbo.DimChannel (ChannelKey);
GO

ALTER TABLE dbo.FactSubscriberEvents ADD
    CONSTRAINT FK_FactSubscriberEv_Type   FOREIGN KEY (EventTypeKey)  REFERENCES dbo.DimEventType (EventTypeKey),
    CONSTRAINT FK_FactSubscriberEv_Date   FOREIGN KEY (EventDateKey)  REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactSubscriberEv_Subscr FOREIGN KEY (SubscriberKey) REFERENCES dbo.DimSubscriber (SubscriberKey);
GO

/* ===================== ІНДЕКСИ ===================== */

-- Кластеризовані індекси фактів: за датою події.
-- Партиції куба SSAS вибирають діапазони дат, тому читають лише потрібну частину таблиці.
CREATE UNIQUE CLUSTERED INDEX CIX_FactMovieOrders        ON dbo.FactMovieOrders        (OrderDateKey,   OrderID);
CREATE UNIQUE CLUSTERED INDEX CIX_FactInvoices           ON dbo.FactInvoices           (BillingMonthKey, InvoiceID);
CREATE UNIQUE CLUSTERED INDEX CIX_FactPayments           ON dbo.FactPayments           (PaymentDateKey, PaymentID);
CREATE UNIQUE CLUSTERED INDEX CIX_FactSubscriptionEvents ON dbo.FactSubscriptionEvents (EventDateKey,   SubscriptionID, EventTypeKey);
CREATE UNIQUE CLUSTERED INDEX CIX_FactSubscriberEvents   ON dbo.FactSubscriberEvents   (EventDateKey,   SubscriberID,   EventTypeKey);
GO

-- SCD Type 2: одна версія абонента не може починатися двічі,
-- і в кожного абонента тільки одна поточна версія.
CREATE UNIQUE NONCLUSTERED INDEX UX_DimSubscriber_Version
    ON dbo.DimSubscriber (SubscriberID, ValidFrom);
CREATE UNIQUE NONCLUSTERED INDEX UX_DimSubscriber_Current
    ON dbo.DimSubscriber (SubscriberID) WHERE IsCurrent = 1;
-- Пошук версії на дату події під час завантаження фактів (Lookup)
CREATE NONCLUSTERED INDEX IX_DimSubscriber_Lookup
    ON dbo.DimSubscriber (SubscriberID, ValidFrom, ValidTo) INCLUDE (SubscriberKey);
GO

-- Допоміжні індекси для аналітичних запитів по абонентах та фільмах
CREATE NONCLUSTERED INDEX IX_FactOrders_Movie      ON dbo.FactMovieOrders (MovieKey)      INCLUDE (NetRevenue, OrdersCount);
CREATE NONCLUSTERED INDEX IX_FactOrders_Subscriber ON dbo.FactMovieOrders (SubscriberKey) INCLUDE (MovieKey, NetRevenue);
CREATE NONCLUSTERED INDEX IX_FactInvoices_Subscriber ON dbo.FactInvoices  (SubscriberKey) INCLUDE (TotalAmount, PaidAmount, DebtAmount);
CREATE NONCLUSTERED INDEX IX_FactPayments_Invoice    ON dbo.FactPayments  (InvoiceID)     INCLUDE (Amount);
GO