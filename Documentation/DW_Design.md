# Проєкт сховища даних CableTV_DW (варіант 10, «Кабельне телебачення»)

## 1. Підхід

Сховище побудоване за методологією Кімбола: **схема «зірка»** (виміри денормалізовані, без «сніжинок»),
кілька таблиць фактів, що спільно використовують узгоджені виміри («шина вимірів»).
Джерело - OLTP-база `CableTV_OLTP` (9 нормалізованих таблиць). Призначення сховища - швидка аналітика
для п'яти обов'язкових звітів варіанта 10, куба SSAS і звітів.

Навіщо окреме сховище, якщо дані вже є в OLTP:
- OLTP оптимізована під короткі транзакції, а аналітичні запити сканують мільйони рядків (рейтинг фільмів за 5 років ≈ 1 с);
- у сховищі зберігається **історія змін** абонентів (SCD Type 2), якої в OLTP немає;
- виміри підготовлені для аналізу: вікові групи, смуги рейтингу, час доби, сезон;
- аналітичне навантаження не заважає роботі оперативної бази.

## 2. Матриця шини (факти × виміри)

| Таблиця фактів | Date | Time | Subscriber | Channel | Movie | OrderStatus | InvoiceStatus | PaymentMethod | EventType |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| FactMovieOrders | ✔ | ✔ | ✔ | | ✔ | ✔ | | | |
| FactInvoices | ✔✔✔ | | ✔ | | | | ✔ | | |
| FactPayments | ✔✔ | ✔ | ✔ | | | | | ✔ | |
| FactSubscriptionEvents | ✔ | | ✔ | ✔ | | | | | ✔ |
| FactSubscriberEvents | ✔ | | ✔ | | | | | | ✔ |

`✔✔✔` - роль-гравець (role-playing) виміру дат: у `FactInvoices` це місяць нарахування, дата виставлення та кінцева дата оплати; у `FactPayments` - дата платежу та місяць нарахування оплаченого рахунку.

## 3. Таблиці фактів

| Факт | Зерно (1 рядок =) | Джерело | Основні міри |
|---|---|---|---|
| FactMovieOrders | одне замовлення фільму | MovieOrders (+Movies) | OrdersCount, ListPrice, PriceCharged, DiscountAmount, NetRevenue, WatchProgressPercent |
| FactInvoices | один місячний рахунок | Invoices | ChannelsAmount, MoviesAmount, TotalAmount, PaidAmount, DebtAmount, InvoicesCount |
| FactPayments | один платіж | Payments (+Invoices) | Amount, PaymentsCount, DaysFromIssue |
| FactSubscriptionEvents | одне підключення або відключення каналу | SubscriberChannels | EventsCount, ConnectionDelta (±1), MonthlyPrice, MonthlyRevenueDelta, ActiveDays |
| FactSubscriberEvents | одне укладення або розірвання договору | Subscribers | EventsCount, SubscriberDelta (±1) |

Події (±1) - це класичний спосіб отримати динаміку: **накопичення Delta по даті дає розмір бази або кількість
активних підключень** на будь-який момент, без окремих знімків. У кубі це робиться MDX-обчисленням.

Вироджені виміри: `OrderID`, `InvoiceID`, `PaymentID`, `SubscriptionID`, `SubscriberID` - бізнес-ключі в таблицях фактів
(зв'язок із джерелом, ідемпотентне завантаження, Distinct Count).

## 4. Виміри

| Вимір | Рядків (орієнтовно) | Тип | Опис |
|---|---|---|---|
| DimDate | 4 017 | статичний | календар 2017-2027, укр. назви, квартал, сезон, вихідні, ISO-тиждень |
| DimTime | 24 | статичний | година доби, частина доби (ніч/ранок/день/вечір) |
| DimSubscriber | ≈120 000 + версії | **SCD Type 2** | абонент: ПІБ, вік. група, адреса, статус |
| DimChannel | 300 | Type 1 | канал + його група (денормалізовано) |
| DimMovie | 10 000 | Type 1 | фільм + жанр, десятиліття, смуги тривалості та рейтингу |
| DimOrderStatus | 3 | статичний | Completed / Cancelled / Refunded |
| DimInvoiceStatus | 4 | статичний | Unpaid / PartiallyPaid / Paid / Overdue |
| DimPaymentMethod | 5 | статичний | картка, Apple Pay, Google Pay, переказ, термінал |
| DimEventType | 4 | статичний | підключення/відключення каналу, укладення/розірвання договору |

Усього 9 вимірів (вимога методички: не менше 5).

## 5. SCD Type 2 для DimSubscriber

- **Type 2** (нова версія рядка при зміні): `City`, `District`, `StreetAddress`, `AccountStatus`.
- **Type 1** (перезапис в усіх версіях): ПІБ, телефон, e-mail, `AgeGroup`.
- Поля версії: `ValidFrom`, `ValidTo` (відкрита версія має `9999-12-31`), `IsCurrent`, `VersionNo`, `RowHash`.
- Перша версія абонента починається з `1900-01-01` (початок історії).
- Зміну виявляють порівнянням `RowHash` (SHA2-256 від Type 2 атрибутів) джерела та сховища.
- При завантаженні фактів сурогатний ключ беруть за **датою події**: `ValidFrom <= дата події < ValidTo`.
  Тому старі факти лишаються прив'язаними до старої адреси, а нові - до нової.
- Цілісність забезпечують обмеження: лише одна поточна версія на абонента (унікальний фільтрований індекс),
  `ValidFrom < ValidTo`, узгодженість `IsCurrent` та `ValidTo` (CHECK).

## 6. Ключі та «невідомі» члени

- Усі виміри мають **сурогатні ключі** (цілі числа), незалежні від ключів OLTP. Для `DimDate` ключ - `YYYYMMDD`.
- У `DimSubscriber`, `DimChannel`, `DimMovie` та малих довідниках є рядок з ключем **-1 «Невідомо»**. Якщо Lookup
  не знайшов відповідність, факт не втрачається, а потрапляє на «Невідомо», і ми бачимо це у звіті.
- У `FactSubscriptionEvents`/`FactSubscriberEvents` немає порожніх дат: відключення - окремий рядок-подія,
  тому `NULL` у зовнішніх ключах не виникає.

## 7. Аудит і керування завантаженням

| Об'єкт | Призначення |
|---|---|
| audit.ETLBatch | одна партія = один запуск головного пакета (тип: Initial / Incremental, статус, час) |
| audit.PackageLog | по кожному пакету та завданню: прочитано / вставлено / оновлено / відхилено рядків, помилка |
| audit.RejectedRows | рядки, відхилені потоком даних (код і опис помилки, значення рядка) |
| audit.ErrorLog | помилки з обробника подій OnError |
| etl.Watermark | найбільший завантажений ключ джерела для кожної таблиці фактів (інкрементальне завантаження) |

Усі таблиці фактів і виміри містять `InsertBatchID` (і `UpdateBatchID`, де записи оновлюються): кожен рядок
можна простежити до партії завантаження. Процедури `audit.usp_*` викликає SSIS через Execute SQL Task.

## 8. Як сховище обслуговує п'ять обов'язкових звітів

| № | Звіт | Таблиці фактів | Виміри |
|---|---|---|---|
| 1 | Рейтинг популярності кінофільмів | FactMovieOrders | Movie (жанр, рік, рейтинг), Date, OrderStatus |
| 2 | Споживча орієнтація абонентів | FactMovieOrders, FactSubscriptionEvents | Subscriber (вік. група, місто), Movie (жанр), Channel (група каналів) |
| 3 | Фінансовий звіт за місяць | FactInvoices, FactPayments | Date (місяць нарахування, дата платежу), InvoiceStatus, PaymentMethod |
| 4 | Аналіз підключень каналів | FactSubscriptionEvents | Channel (група, якість), Date, EventType |
| 5 | Динаміка абонентської бази | FactSubscriberEvents | Date, Subscriber (місто, вік. група), EventType |

## 9. Порядок створення та завантаження

Скрипти (папка `Database/DW/`):
1. `CREATE_DW_DATABASE.sql` - база даних (3 ГБ дані, 1 ГБ журнал, SIMPLE).
2. `CREATE_DW_TABLES.sql` - схеми, журнали, виміри, факти.
3. `CREATE_DW_CONSTRAINTS_INDEXES.sql` - CHECK, FK, індекси.
4. `CREATE_DW_PROCEDURES.sql` - процедури аудиту.
5. `LOAD_DW_STATIC_DIMENSIONS.sql` - календар, час, довідники, невідомі члени.

Порядок завантаження пакетами SSIS: виміри (DimChannel, DimMovie, DimSubscriber з SCD2) → факти
(FactMovieOrders, FactInvoices, FactPayments, FactSubscriptionEvents, FactSubscriberEvents).
