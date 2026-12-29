/* ============================================================
   01_Dictionaries.sql
   Довідники: групи каналів (15), канали (300), жанри (20)
   + допоміжні таблиці ваг у схемі gen (потрібні наступним скриптам)
   Запускати ПІСЛЯ BULK_LOAD_PREPARE.sql
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

-- ---------- Перевірки перед запуском ----------
IF COL_LENGTH(N'dbo.Subscribers', N'Balance') IS NOT NULL
    THROW 51000, N'У таблиці Subscribers є поле Balance: це стара структура. Перестворіть базу скриптами CREATE_DATABASE ... CREATE_PROCEDURES з нової версії.', 1;

IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 1 AND is_disabled = 0)
    THROW 51001, N'Тригери ввімкнені. Спочатку виконайте BULK_LOAD_PREPARE.sql.', 1;

IF EXISTS (SELECT 1 FROM dbo.ChannelGroups) OR EXISTS (SELECT 1 FROM dbo.Genres) OR EXISTS (SELECT 1 FROM dbo.Channels)
    THROW 51002, N'Довідники вже заповнені. Для повторного запуску виконайте 00_ResetData.sql.', 1;

IF SCHEMA_ID(N'gen') IS NULL EXEC (N'CREATE SCHEMA gen AUTHORIZATION dbo');

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Групи каналів...';

-- ---------- 1. Групи каналів ----------
INSERT dbo.ChannelGroups (GroupName, Description, BaseMonthlyPrice) VALUES
 (N'Загальнонаціональні',          N'Національні загальнодоступні телеканали',        60.00),
 (N'Новини',                       N'Інформаційні та новинні канали',                 45.00),
 (N'Кіно',                         N'Художні фільми різних жанрів',                   80.00),
 (N'Серіали',                      N'Телесеріали та драматичні шоу',                  75.00),
 (N'Спорт',                        N'Спортивні трансляції та програми',               95.00),
 (N'Дитячі',                       N'Мультфільми та освітні програми для дітей',      50.00),
 (N'Музичні',                      N'Музичні канали та концерти',                     40.00),
 (N'Пізнавальні',                  N'Наука, історія, технології',                     55.00),
 (N'Розважальні',                  N'Шоу, гумор, розважальні програми',               50.00),
 (N'Регіональні',                  N'Місцеві та регіональні канали',                  30.00),
 (N'Ретро',                        N'Класичне кіно та архівні програми',              40.00),
 (N'Кулінарія та стиль життя',     N'Кулінарія, мода, здорове життя',                 45.00),
 (N'Природа та подорожі',          N'Документалістика про природу та мандрівки',      55.00),
 (N'HD Преміум',                   N'Преміальні канали у високій якості',            150.00),
 (N'Бізнес та економіка',          N'Фінанси, ринки, підприємництво',                 70.00);

-- ---------- 2. Жанри ----------
-- Порядок важливий: GenreID 11 = Мультфільм, 12 = Сімейний (на це спираються 03_Subscribers.sql)
INSERT dbo.Genres (GenreName) VALUES
 (N'Бойовик'), (N'Комедія'), (N'Драма'), (N'Трилер'), (N'Жахи'),
 (N'Фантастика'), (N'Фентезі'), (N'Мелодрама'), (N'Детектив'), (N'Пригоди'),
 (N'Мультфільм'), (N'Сімейний'), (N'Документальний'), (N'Історичний'), (N'Військовий'),
 (N'Кримінал'), (N'Біографія'), (N'Мюзикл'), (N'Вестерн'), (N'Спортивний');

-- ---------- 3. Допоміжні таблиці ваг (сума кожної = 100) ----------
DROP TABLE IF EXISTS gen.GenreWeight;
DROP TABLE IF EXISTS gen.GroupWeight;
CREATE TABLE gen.GenreWeight (GenreID INT NOT NULL PRIMARY KEY, Weight INT NOT NULL);
CREATE TABLE gen.GroupWeight (GroupID INT NOT NULL PRIMARY KEY, Weight INT NOT NULL);

INSERT gen.GenreWeight (GenreID, Weight) VALUES
 (1,12),(2,13),(3,12),(4,9),(5,6),(6,8),(7,4),(8,8),(9,6),(10,5),
 (11,4),(12,3),(13,2),(14,1),(15,1),(16,2),(17,1),(18,1),(19,1),(20,1);

INSERT gen.GroupWeight (GroupID, Weight) VALUES
 (1,18),(2,10),(3,12),(4,12),(5,9),(6,9),(7,5),(8,5),(9,6),(10,4),
 (11,3),(12,3),(13,2),(14,1),(15,1);

IF (SELECT SUM(Weight) FROM gen.GenreWeight) <> 100 OR (SELECT SUM(Weight) FROM gen.GroupWeight) <> 100
    THROW 51003, N'Суми ваг жанрів або груп каналів мають дорівнювати 100.', 1;

IF (SELECT COUNT(*) FROM dbo.Genres) <> 20 OR (SELECT COUNT(*) FROM dbo.ChannelGroups) <> 15
    THROW 51004, N'Очікується 20 жанрів і 15 груп каналів.', 1;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Канали...';

-- ---------- 4. Канали: 15 груп x 4 основи назви x 5 варіантів = 300 ----------
CREATE TABLE #Stem (GroupID INT NOT NULL, StemNo INT NOT NULL, Stem NVARCHAR(100) NOT NULL);
INSERT #Stem (GroupID, StemNo, Stem) VALUES
 (1,1,N'Перший Столичний'),  (1,2,N'Українське ТБ'),   (1,3,N'Центральний Канал'), (1,4,N'Національна Хвиля'),
 (2,1,N'Новини 24/7'),       (2,2,N'Інфо Експрес'),    (2,3,N'Світ Сьогодні'),     (2,4,N'Ранковий Вісник'),
 (3,1,N'Кіноманія'),         (3,2,N'Золотий Кадр'),    (3,3,N'Прем-єра Хіт'),      (3,4,N'Кіно Вечір'),
 (4,1,N'Серіал Плюс'),       (4,2,N'Мелодрама ТВ'),    (4,3,N'Детектив Ніч'),      (4,4,N'Сага ТБ'),
 (5,1,N'Спорт Арена'),       (5,2,N'Чемпіон ТВ'),      (5,3,N'Футбол Live'),       (5,4,N'Фітнес Тайм'),
 (6,1,N'Мультляндія'),       (6,2,N'Веселка ТВ'),      (6,3,N'Казковий Світ'),     (6,4,N'Юний Розумник'),
 (7,1,N'Музика Дня'),        (7,2,N'Хіт Парад'),       (7,3,N'Рок Хвиля'),         (7,4,N'Етно Мотив'),
 (8,1,N'Знання ТВ'),         (8,2,N'Історія Світу'),   (8,3,N'Наука Сьогодні'),    (8,4,N'Відкриття'),
 (9,1,N'Шоу Тайм'),          (9,2,N'Гумор ТВ'),        (9,3,N'Весела Хата'),       (9,4,N'Вечірнє Шоу'),
 (10,1,N'Львів Місто'),      (10,2,N'Карпати ТВ'),     (10,3,N'Галичина Live'),    (10,4,N'Західний Експрес'),
 (11,1,N'Ретро Кіно'),       (11,2,N'Золота Колекція'),(11,3,N'Класика Екрану'),   (11,4,N'Старе Кіно'),
 (12,1,N'Смачна Кухня'),     (12,2,N'Домашній Затишок'),(12,3,N'Мода і Стиль'),    (12,4,N'Здорове Життя'),
 (13,1,N'Дика Природа'),     (13,2,N'Мандрівник'),     (13,3,N'Океан ТВ'),         (13,4,N'Планета Земля'),
 (14,1,N'Преміум Кіно'),     (14,2,N'Ультра Світ'),    (14,3,N'Діамант ТВ'),       (14,4,N'Люкс Шоу'),
 (15,1,N'Бізнес Час'),       (15,2,N'Фінанс Тайм'),    (15,3,N'Економіка Плюс'),   (15,4,N'Ринок і Гроші');

CREATE TABLE #Suffix (SufNo INT NOT NULL, Suffix NVARCHAR(20) NOT NULL);
INSERT #Suffix (SufNo, Suffix) VALUES (1, N''), (2, N' HD'), (3, N' Плюс'), (4, N' 2'), (5, N' Ukraine');

-- Базова ціна каналу (грн/міс) залежить від групи
CREATE TABLE #GP (GroupID INT NOT NULL, BasePrice DECIMAL(10,2) NOT NULL);
INSERT #GP (GroupID, BasePrice) VALUES
 (1,18),(2,22),(3,35),(4,30),(5,45),(6,25),(7,15),(8,25),(9,20),(10,10),(11,15),(12,20),(13,25),(14,60),(15,30);

SELECT s.GroupID, s.StemNo, s.Stem, f.SufNo, f.Suffix, gp.BasePrice,
       (CHECKSUM(NEWID()) & 2147483647) AS r1,
       (CHECKSUM(NEWID()) & 2147483647) AS r2,
       (CHECKSUM(NEWID()) & 2147483647) AS r3
INTO #ChStage
FROM #Stem s
CROSS JOIN #Suffix f
JOIN #GP gp ON gp.GroupID = s.GroupID;

INSERT dbo.Channels (GroupID, ChannelName, ChannelNumber, Language, Resolution, MonthlyPrice, IsActive)
SELECT
    x.GroupID,
    x.Stem + x.Suffix,
    ROW_NUMBER() OVER (ORDER BY x.GroupID, x.StemNo, x.SufNo),
    CASE WHEN x.GroupID NOT IN (1, 2, 10) AND x.r1 % 12 = 0 THEN N'Англійська'
         WHEN x.GroupID NOT IN (1, 2, 10) AND x.r1 % 12 = 1 THEN N'Польська'
         ELSE N'Українська' END,
    CASE WHEN x.GroupID = 14 THEN CASE WHEN x.SufNo IN (2, 5) THEN '4K' ELSE 'HD' END
         WHEN x.SufNo IN (2, 3) THEN 'HD'
         WHEN x.SufNo = 5 THEN CASE WHEN x.r2 % 2 = 0 THEN 'HD' ELSE 'SD' END
         ELSE 'SD' END,
    CAST(ROUND(x.BasePrice * (80 + x.r3 % 61) / 100.0
               + CASE WHEN x.SufNo IN (2, 3) THEN 8 WHEN x.SufNo = 5 THEN 4 ELSE 0 END, 0) AS DECIMAL(10,2)),
    1
FROM #ChStage x
ORDER BY x.GroupID, x.StemNo, x.SufNo;

-- ---------- Підсумок ----------
SELECT N'ChannelGroups' AS TableName, COUNT(*) AS RowsCount FROM dbo.ChannelGroups
UNION ALL SELECT N'Channels', COUNT(*) FROM dbo.Channels
UNION ALL SELECT N'Genres',   COUNT(*) FROM dbo.Genres;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Готово: довідники заповнено.';