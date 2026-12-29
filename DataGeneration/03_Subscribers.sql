/* ============================================================
   03_Subscribers.sql
   120 000 абонентів:
     - 25 000 "стартова база" (договори 2017-2021, до початку історії)
     - 95 000 нових абонентів 2022-2026 (з наростанням по роках)
     - ~24% розірвали договір (Disconnected), ~4% призупинені (Suspended)
   Також створює gen.SubscriberProfile (допоміжна таблиця):
     період активності, рівень активності, улюблений жанр/група каналів,
     "платіжна поведінка". Її використовують скрипти 04, 05, 06.
   Запускати після 02_Movies.sql
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 1 AND is_disabled = 0)
    THROW 51020, N'Тригери ввімкнені. Спочатку виконайте BULK_LOAD_PREPARE.sql.', 1;
IF OBJECT_ID(N'gen.GenreWeight') IS NULL OR OBJECT_ID(N'gen.GroupWeight') IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Movies)
    THROW 51021, N'Спочатку виконайте 01_Dictionaries.sql та 02_Movies.sql.', 1;
IF EXISTS (SELECT 1 FROM dbo.Subscribers)
    THROW 51022, N'Таблиця Subscribers уже заповнена. Для повторного запуску виконайте 00_ResetData.sql.', 1;

-- ---------- Параметри ----------
DECLARE @Total            INT  = 120000;
DECLARE @BaseCount        INT  = 25000;          -- стартова база
DECLARE @BaseStart        DATE = '2017-01-01';   -- договори стартової бази: 2017-01-01 .. 2021-12-31
DECLARE @HistoryStart     DATE = '2022-01-01';
DECLARE @HistoryEnd       DATE = '2026-12-28';
DECLARE @ChurnMaxContract DATE = '2026-08-20';   -- розірвати договір можуть лише ті, хто підписав його не пізніше
DECLARE @TermEndMax       DATE = '2026-12-20';
DECLARE @SuspMaxContract  DATE = '2026-05-31';
DECLARE @SuspStart        DATE = '2026-06-01';

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Підготовка списків імен, міст, вулиць...';

-- ---------- Списки ----------
CREATE TABLE #MaleName (Id INT NOT NULL PRIMARY KEY, Name NVARCHAR(50) NOT NULL);
INSERT #MaleName (Id, Name)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.Name
FROM (VALUES
 (N'Олександр'),(N'Андрій'),(N'Віктор'),(N'Володимир'),(N'Іван'),(N'Михайло'),(N'Сергій'),(N'Олег'),(N'Юрій'),(N'Богдан'),
 (N'Петро'),(N'Тарас'),(N'Роман'),(N'Василь'),(N'Дмитро'),(N'Максим'),(N'Назар'),(N'Ярослав'),(N'Анатолій'),(N'Микола'),
 (N'Ігор'),(N'Павло'),(N'Степан'),(N'Орест'),(N'Остап'),(N'Святослав'),(N'Денис'),(N'Артем'),(N'Євген'),(N'Віталій'),
 (N'Станіслав'),(N'Руслан'),(N'Леонід'),(N'Григорій'),(N'Едуард'),(N'Любомир'),(N'Данило'),(N'Марко'),(N'Зеновій'),(N'Костянтин')
) v(Name);

CREATE TABLE #FemaleName (Id INT NOT NULL PRIMARY KEY, Name NVARCHAR(50) NOT NULL);
INSERT #FemaleName (Id, Name)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.Name
FROM (VALUES
 (N'Олена'),(N'Наталія'),(N'Ірина'),(N'Оксана'),(N'Марія'),(N'Анна'),(N'Світлана'),(N'Тетяна'),(N'Людмила'),(N'Галина'),
 (N'Юлія'),(N'Катерина'),(N'Ольга'),(N'Вікторія'),(N'Надія'),(N'Лариса'),(N'Софія'),(N'Дарина'),(N'Христина'),(N'Марта'),
 (N'Ярослава'),(N'Леся'),(N'Уляна'),(N'Олеся'),(N'Валентина'),(N'Алла'),(N'Ніна'),(N'Зоряна'),(N'Богдана'),(N'Інна'),
 (N'Вероніка'),(N'Діана'),(N'Яна'),(N'Єва'),(N'Аліна'),(N'Злата'),(N'Мирослава'),(N'Василина'),(N'Соломія'),(N'Антоніна')
) v(Name);

-- Прізвища: чоловіча / жіноча форма
CREATE TABLE #Surname (Id INT NOT NULL PRIMARY KEY, M NVARCHAR(60) NOT NULL, F NVARCHAR(60) NOT NULL);
INSERT #Surname (Id, M, F)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.M, v.F
FROM (VALUES
 (N'Коваленко',N'Коваленко'),(N'Шевченко',N'Шевченко'),(N'Бондаренко',N'Бондаренко'),(N'Бойко',N'Бойко'),(N'Ткаченко',N'Ткаченко'),
 (N'Кравченко',N'Кравченко'),(N'Мельник',N'Мельник'),(N'Мороз',N'Мороз'),(N'Савченко',N'Савченко'),(N'Литвин',N'Литвин'),
 (N'Петренко',N'Петренко'),(N'Іваненко',N'Іваненко'),(N'Лисенко',N'Лисенко'),(N'Мартинюк',N'Мартинюк'),(N'Гнатюк',N'Гнатюк'),
 (N'Ковальчук',N'Ковальчук'),(N'Романюк',N'Романюк'),(N'Василюк',N'Василюк'),(N'Левченко',N'Левченко'),(N'Гончаренко',N'Гончаренко'),
 (N'Поліщук',N'Поліщук'),(N'Панченко',N'Панченко'),(N'Олійник',N'Олійник'),(N'Кушнір',N'Кушнір'),(N'Руденко',N'Руденко'),
 (N'Павлюк',N'Павлюк'),(N'Мазур',N'Мазур'),(N'Данильчук',N'Данильчук'),(N'Яремчук',N'Яремчук'),(N'Микитюк',N'Микитюк'),
 (N'Стельмах',N'Стельмах'),(N'Гаврилюк',N'Гаврилюк'),(N'Бабій',N'Бабій'),(N'Козак',N'Козак'),(N'Лукаш',N'Лукаш'),
 (N'Остапчук',N'Остапчук'),(N'Дмитрук',N'Дмитрук'),(N'Рибак',N'Рибак'),(N'Тимошенко',N'Тимошенко'),(N'Мельничук',N'Мельничук'),
 (N'Вовк',N'Вовк'),(N'Гринчишин',N'Гринчишин'),(N'Сидорчук',N'Сидорчук'),(N'Островський',N'Островська'),(N'Левицький',N'Левицька'),
 (N'Грабовський',N'Грабовська'),(N'Кравецький',N'Кравецька'),(N'Яблонський',N'Яблонська'),(N'Білецький',N'Білецька'),(N'Вишневський',N'Вишневська')
) v(M, F);

-- По батькові: від чоловічого імені батька
CREATE TABLE #Father (Id INT NOT NULL PRIMARY KEY, M NVARCHAR(60) NOT NULL, F NVARCHAR(60) NOT NULL);
INSERT #Father (Id, M, F)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.M, v.F
FROM (VALUES
 (N'Олександрович',N'Олександрівна'),(N'Іванович',N'Іванівна'),(N'Петрович',N'Петрівна'),(N'Миколайович',N'Миколаївна'),
 (N'Володимирович',N'Володимирівна'),(N'Андрійович',N'Андріївна'),(N'Богданович',N'Богданівна'),(N'Михайлович',N'Михайлівна'),
 (N'Васильович',N'Василівна'),(N'Сергійович',N'Сергіївна'),(N'Вікторович',N'Вікторівна'),(N'Юрійович',N'Юріївна'),
 (N'Степанович',N'Степанівна'),(N'Романович',N'Романівна'),(N'Тарасович',N'Тарасівна'),(N'Олегович',N'Олегівна'),
 (N'Ігорович',N'Ігорівна'),(N'Павлович',N'Павлівна'),(N'Дмитрович',N'Дмитрівна'),(N'Євгенович',N'Євгенівна'),
 (N'Анатолійович',N'Анатоліївна'),(N'Ярославович',N'Ярославівна'),(N'Орестович',N'Орестівна'),(N'Григорович',N'Григорівна'),
 (N'Максимович',N'Максимівна'),(N'Леонідович',N'Леонідівна'),(N'Віталійович',N'Віталіївна'),(N'Денисович',N'Денисівна'),
 (N'Станіславович',N'Станіславівна'),(N'Зіновійович',N'Зіновіївна')
) v(M, F);

CREATE TABLE #Street (Id INT NOT NULL PRIMARY KEY, Name NVARCHAR(80) NOT NULL);
INSERT #Street (Id, Name)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.Name
FROM (VALUES
 (N'вул. Шевченка'),(N'вул. Франка'),(N'вул. Лесі Українки'),(N'вул. Грушевського'),(N'вул. Незалежності'),(N'вул. Стуса'),
 (N'вул. Бандери'),(N'вул. Мазепи'),(N'вул. Січових Стрільців'),(N'вул. Сагайдачного'),(N'вул. Лисенка'),(N'вул. Дорошенка'),
 (N'вул. Городоцька'),(N'вул. Зелена'),(N'вул. Садова'),(N'вул. Лугова'),(N'вул. Миру'),(N'вул. Соборна'),
 (N'вул. Центральна'),(N'вул. Польова'),(N'вул. Берегова'),(N'вул. Київська'),(N'вул. Львівська'),(N'просп. Свободи'),
 (N'просп. Перемоги'),(N'вул. Богуна'),(N'вул. Хмельницького'),(N'вул. Коновальця'),(N'вул. Чорновола'),(N'вул. Стефаника'),
 (N'вул. Весняна'),(N'вул. Молодіжна')
) v(Name);

-- Міста: ваги (сума = 100)
CREATE TABLE #City (Id INT NOT NULL PRIMARY KEY, City NVARCHAR(100) NOT NULL, Weight INT NOT NULL);
INSERT #City (Id, City, Weight)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.City, v.Weight
FROM (VALUES
 (N'Львів',22),(N'Київ',14),(N'Харків',8),(N'Одеса',8),(N'Дніпро',8),(N'Тернопіль',4),(N'Івано-Франківськ',5),(N'Луцьк',4),
 (N'Рівне',4),(N'Хмельницький',3),(N'Чернівці',4),(N'Ужгород',3),(N'Вінниця',4),(N'Житомир',3),(N'Полтава',3),
 (N'Черкаси',2),(N'Суми',1)
) v(City, Weight);

IF (SELECT SUM(Weight) FROM #City) <> 100
    THROW 51023, N'Сума ваг міст має дорівнювати 100.', 1;

-- Слоти (100 штук) для вибору за вагами
CREATE TABLE #CitySlot (Slot INT NOT NULL PRIMARY KEY, City NVARCHAR(100) NOT NULL);
;WITH w AS (
    SELECT City, Weight, SUM(Weight) OVER (ORDER BY Id ROWS UNBOUNDED PRECEDING) AS CumW FROM #City
),
n AS (SELECT TOP (100) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n FROM sys.all_objects)
INSERT #CitySlot (Slot, City)
SELECT n.n, w.City FROM n JOIN w ON n.n >= w.CumW - w.Weight AND n.n < w.CumW;

CREATE TABLE #GenreSlot (Slot INT NOT NULL PRIMARY KEY, GenreID INT NOT NULL);
;WITH w AS (
    SELECT GenreID, Weight, SUM(Weight) OVER (ORDER BY GenreID ROWS UNBOUNDED PRECEDING) AS CumW FROM gen.GenreWeight
),
n AS (SELECT TOP (100) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n FROM sys.all_objects)
INSERT #GenreSlot (Slot, GenreID)
SELECT n.n, w.GenreID FROM n JOIN w ON n.n >= w.CumW - w.Weight AND n.n < w.CumW;

CREATE TABLE #GroupSlot (Slot INT NOT NULL PRIMARY KEY, GroupID INT NOT NULL);
;WITH w AS (
    SELECT GroupID, Weight, SUM(Weight) OVER (ORDER BY GroupID ROWS UNBOUNDED PRECEDING) AS CumW FROM gen.GroupWeight
),
n AS (SELECT TOP (100) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n FROM sys.all_objects)
INSERT #GroupSlot (Slot, GroupID)
SELECT n.n, w.GroupID FROM n JOIN w ON n.n >= w.CumW - w.Weight AND n.n < w.CumW;

IF (SELECT COUNT(*) FROM #CitySlot) <> 100 OR (SELECT COUNT(*) FROM #GenreSlot) <> 100 OR (SELECT COUNT(*) FROM #GroupSlot) <> 100
    THROW 51024, N'Не вдалося побудувати слоти за вагами.', 1;

DECLARE @nMale   INT = (SELECT COUNT(*) FROM #MaleName);
DECLARE @nFemale INT = (SELECT COUNT(*) FROM #FemaleName);
DECLARE @nSur    INT = (SELECT COUNT(*) FROM #Surname);
DECLARE @nFat    INT = (SELECT COUNT(*) FROM #Father);
DECLARE @nStr    INT = (SELECT COUNT(*) FROM #Street);

-- ---------- Випадкові числа ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Випадкові значення...';

SELECT t.n,
       (CHECKSUM(NEWID()) & 2147483647) AS r1,  (CHECKSUM(NEWID()) & 2147483647) AS r2,
       (CHECKSUM(NEWID()) & 2147483647) AS r3,  (CHECKSUM(NEWID()) & 2147483647) AS r4,
       (CHECKSUM(NEWID()) & 2147483647) AS r5,  (CHECKSUM(NEWID()) & 2147483647) AS r6,
       (CHECKSUM(NEWID()) & 2147483647) AS r7,  (CHECKSUM(NEWID()) & 2147483647) AS r8,
       (CHECKSUM(NEWID()) & 2147483647) AS r9,  (CHECKSUM(NEWID()) & 2147483647) AS r10,
       (CHECKSUM(NEWID()) & 2147483647) AS r11, (CHECKSUM(NEWID()) & 2147483647) AS r12,
       (CHECKSUM(NEWID()) & 2147483647) AS r13, (CHECKSUM(NEWID()) & 2147483647) AS r14,
       (CHECKSUM(NEWID()) & 2147483647) AS r15, (CHECKSUM(NEWID()) & 2147483647) AS r16,
       (CHECKSUM(NEWID()) & 2147483647) AS r17, (CHECKSUM(NEWID()) & 2147483647) AS r18,
       (CHECKSUM(NEWID()) & 2147483647) AS r19, (CHECKSUM(NEWID()) & 2147483647) AS r20,
       (CHECKSUM(NEWID()) & 2147483647) AS r21, (CHECKSUM(NEWID()) & 2147483647) AS r22,
       (CHECKSUM(NEWID()) & 2147483647) AS r23, (CHECKSUM(NEWID()) & 2147483647) AS r24
INTO #S
FROM (
    SELECT TOP (@Total) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
    FROM sys.all_columns a CROSS JOIN sys.all_columns b
) t;

-- ---------- Дата договору та номер абонента ----------
-- Нові абоненти по роках: 2022 - 14000, 2023 - 16000, 2024 - 19000, 2025 - 22000, 2026 - 24000 (разом 95000)
SELECT s.*,
       CAST(ROW_NUMBER() OVER (ORDER BY cd.ContractDate, s.n) AS INT) AS SubscriberID,
       cd.ContractDate
INTO #S2
FROM #S s
CROSS APPLY (
    SELECT CASE WHEN s.n <= @BaseCount              THEN 0
                WHEN s.n - @BaseCount <= 14000      THEN 2022
                WHEN s.n - @BaseCount <= 30000      THEN 2023
                WHEN s.n - @BaseCount <= 49000      THEN 2024
                WHEN s.n - @BaseCount <= 71000      THEN 2025
                ELSE 2026 END AS Yr
) y
CROSS APPLY (
    SELECT CASE WHEN y.Yr = 0 THEN DATEADD(DAY, s.r1 % 1826, @BaseStart)
                ELSE DATEADD(DAY, s.r1 % CASE WHEN y.Yr = 2026 THEN 349 ELSE 365 END, DATEFROMPARTS(y.Yr, 1, 1)) END AS ContractDate
) cd;

-- ---------- Повний набір атрибутів ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Формування атрибутів...';

SELECT
    s.SubscriberID,
    s.ContractDate,
    'CTV' + RIGHT('0000000' + CAST(s.SubscriberID AS VARCHAR(10)), 7)                                   AS AccountNumber,
    CASE WHEN g.Gender = 0 THEN sn.M ELSE sn.F END                                                       AS LastName,
    CASE WHEN g.Gender = 0 THEN mn.Name ELSE fn.Name END                                                 AS FirstName,
    CASE WHEN g.Gender = 0 THEN fa.M ELSE fa.F END                                                       AS MiddleName,
    bd.BirthDate,
    '+380'
      + CHOOSE(s.SubscriberID % 13 + 1, '50','63','66','67','68','73','91','93','95','96','97','98','99')
      + RIGHT('0000000' + CAST(CAST(s.SubscriberID AS BIGINT) * 7919 % 10000000 AS VARCHAR(10)), 7)      AS Phone,
    CASE WHEN s.r11 % 100 < 72
         THEN 'sub' + CAST(s.SubscriberID AS VARCHAR(10)) + '@'
              + CHOOSE(s.r12 % 5 + 1, 'gmail.com', 'ukr.net', 'i.ua', 'meta.ua', 'outlook.com') END      AS Email,
    cs.City,
    CASE WHEN cs.City = N'Львів'
         THEN CHOOSE(s.r7 % 6 + 1, N'Галицький', N'Залізничний', N'Личаківський', N'Сихівський', N'Франківський', N'Шевченківський')
         ELSE CHOOSE(s.r7 % 6 + 1, N'Центральний', N'Північний', N'Південний', N'Східний', N'Західний', N'Привокзальний') END AS District,
    stt.Name + N', ' + CAST(1 + s.r9 % 140 AS NVARCHAR(10)) + CASE WHEN s.r9 % 7 = 0 THEN N'А' ELSE N'' END
             + CASE WHEN s.r10 % 8 = 0 THEN N'' ELSE N', кв. ' + CAST(1 + s.r10 % 250 AS NVARCHAR(10)) END AS StreetAddress,
    tm.TerminationDate,
    sts.Status                                                                                           AS AccountStatus,
    -- профіль (для gen.SubscriberProfile)
    w.WStart                                                                                             AS WindowStart,
    w.WEnd                                                                                               AS WindowEnd,
    act.ActivityLevel,
    fg.FavGenreID,
    grs.GroupID                                                                                          AS FavGroupID,
    pb.PayBehavior
INTO #S3
FROM #S2 s
CROSS APPLY (SELECT s.r2 % 2 AS Gender) g
JOIN #MaleName   mn  ON mn.Id  = s.r3 % @nMale
JOIN #FemaleName fn  ON fn.Id  = s.r3 % @nFemale
JOIN #Surname    sn  ON sn.Id  = s.r4 % @nSur
JOIN #Father     fa  ON fa.Id  = s.r5 % @nFat
JOIN #CitySlot   cs  ON cs.Slot = s.r6 % 100
JOIN #Street     stt ON stt.Id = s.r8 % @nStr
-- дата народження: вік на момент договору 18..77 років
CROSS APPLY (
    SELECT DATEADD(DAY, -(s.r15 % 365), DATEADD(YEAR, -(18 + s.r13 % 35 + s.r14 % 25), s.ContractDate)) AS BirthDate
) bd
-- розірвання договору (Disconnected)
CROSS APPLY (
    SELECT CASE WHEN s.ContractDate <= @ChurnMaxContract AND s.r16 % 100 < 24 THEN 1 ELSE 0 END AS IsChurn
) c
-- призупинення (Suspended)
CROSS APPLY (
    SELECT CASE WHEN c.IsChurn = 0 AND s.ContractDate <= @SuspMaxContract AND s.r18 % 100 < 4 THEN 1 ELSE 0 END AS IsSusp
) sp
CROSS APPLY (
    SELECT CASE WHEN DATEADD(DAY, 120, s.ContractDate) < @HistoryStart THEN @HistoryStart
                ELSE DATEADD(DAY, 120, s.ContractDate) END AS TStart
) ts
CROSS APPLY (
    -- дата розірвання: не раніше ніж через 120 днів після договору, зміщена до початку періоду (раннє відключення частіше)
    SELECT CASE WHEN c.IsChurn = 1
                THEN DATEADD(DAY, CAST(FLOOR(DATEDIFF(DAY, ts.TStart, @TermEndMax)
                                             * POWER(CAST((s.r17 % 10000) / 10000.0 AS FLOAT), 1.5)) AS INT), ts.TStart) END AS TerminationDate
) tm
CROSS APPLY (
    SELECT CASE WHEN sp.IsSusp = 1 THEN DATEADD(DAY, s.r19 % 190, @SuspStart) END AS SuspDate
) sd
CROSS APPLY (
    SELECT CASE WHEN c.IsChurn = 1 THEN 'Disconnected' WHEN sp.IsSusp = 1 THEN 'Suspended' ELSE 'Active' END AS Status
) sts
-- період, коли абонент може замовляти фільми / мати підключені канали
CROSS APPLY (
    SELECT CASE WHEN s.ContractDate < @HistoryStart THEN @HistoryStart ELSE s.ContractDate END AS WStart,
           CASE WHEN c.IsChurn = 1 THEN tm.TerminationDate
                WHEN sp.IsSusp = 1 THEN sd.SuspDate
                ELSE @HistoryEnd END AS WEnd
) w
CROSS APPLY (
    SELECT CASE WHEN s.r20 % 100 < 35 THEN 1 WHEN s.r20 % 100 < 80 THEN 2 ELSE 3 END AS ActivityLevel
) act
JOIN #GenreSlot gs  ON gs.Slot  = s.r21 % 100
JOIN #GroupSlot grs ON grs.Slot = s.r22 % 100
CROSS APPLY (
    -- сім'ї з дитячими каналами частіше беруть мультфільми та сімейне кіно (GenreID 11, 12)
    SELECT CASE WHEN grs.GroupID = 6 AND s.r23 % 100 < 70 THEN 11 + s.r23 % 2 ELSE gs.GenreID END AS FavGenreID
) fg
CROSS APPLY (
    -- 1 = платить вчасно, 2 = платить із запізненням, 3 = боржник
    SELECT CASE WHEN sp.IsSusp = 1 THEN 3
                WHEN c.IsChurn = 1 THEN CASE WHEN s.r24 % 100 < 70 THEN 1 WHEN s.r24 % 100 < 85 THEN 2 ELSE 3 END
                ELSE CASE WHEN s.r24 % 100 < 82 THEN 1 WHEN s.r24 % 100 < 94 THEN 2 ELSE 3 END END AS PayBehavior
) pb;

-- ---------- Вставка абонентів ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вставка в dbo.Subscribers...';

SET IDENTITY_INSERT dbo.Subscribers ON;

INSERT dbo.Subscribers (SubscriberID, AccountNumber, LastName, FirstName, MiddleName, BirthDate, Phone, Email,
                        City, District, StreetAddress, ContractDate, TerminationDate, AccountStatus)
SELECT SubscriberID, AccountNumber, LastName, FirstName, MiddleName, BirthDate, Phone, Email,
       City, District, StreetAddress, ContractDate, TerminationDate, AccountStatus
FROM #S3
ORDER BY SubscriberID;

SET IDENTITY_INSERT dbo.Subscribers OFF;

-- ---------- Профіль абонента для наступних скриптів ----------
DROP TABLE IF EXISTS gen.SubscriberProfile;
CREATE TABLE gen.SubscriberProfile (
    SubscriberID  INT     NOT NULL PRIMARY KEY,
    WindowStart   DATE    NOT NULL,
    WindowEnd     DATE    NOT NULL,
    ActivityLevel TINYINT NOT NULL,   -- 1 низька, 2 середня, 3 висока
    FavGenreID    INT     NOT NULL,
    FavGroupID    INT     NOT NULL,
    PayBehavior   TINYINT NOT NULL    -- 1 вчасно, 2 із запізненням, 3 боржник
);

INSERT gen.SubscriberProfile (SubscriberID, WindowStart, WindowEnd, ActivityLevel, FavGenreID, FavGroupID, PayBehavior)
SELECT SubscriberID, WindowStart, WindowEnd, ActivityLevel, FavGenreID, FavGroupID, PayBehavior
FROM #S3;

-- ---------- Підсумок ----------
SELECT AccountStatus, COUNT(*) AS SubscribersCount FROM dbo.Subscribers GROUP BY AccountStatus ORDER BY SubscribersCount DESC;

SELECT YEAR(ContractDate) AS ContractYear, COUNT(*) AS NewSubscribers
FROM dbo.Subscribers GROUP BY YEAR(ContractDate) ORDER BY ContractYear;

SELECT TOP (10) City, COUNT(*) AS SubscribersCount FROM dbo.Subscribers GROUP BY City ORDER BY SubscribersCount DESC;

SELECT COUNT(*) AS TotalSubscribers, COUNT(DISTINCT Phone) AS DistinctPhones, COUNT(DISTINCT AccountNumber) AS DistinctAccounts
FROM dbo.Subscribers;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Готово: абонентів створено.';