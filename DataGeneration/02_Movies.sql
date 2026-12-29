/* ============================================================
   02_Movies.sql
   Каталог кінофільмів: 10 000 унікальних назв.
   Назва = "Іменник (називний) + Іменник (родовий)" [+ номер частини],
   тому граматика завжди коректна, а назви не повторюються.
   Запускати після 01_Dictionaries.sql
   ============================================================ */
USE CableTV_OLTP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 1 AND is_disabled = 0)
    THROW 51010, N'Тригери ввімкнені. Спочатку виконайте BULK_LOAD_PREPARE.sql.', 1;
IF OBJECT_ID(N'gen.GenreWeight') IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Genres)
    THROW 51011, N'Спочатку виконайте 01_Dictionaries.sql.', 1;
IF EXISTS (SELECT 1 FROM dbo.Movies)
    THROW 51012, N'Таблиця Movies уже заповнена. Для повторного запуску виконайте 00_ResetData.sql.', 1;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Підготовка списків...';

DECLARE @Total        INT  = 10000;
DECLARE @HistoryStart DATE = '2022-01-01';
DECLARE @CatalogStart DATE = '2019-01-01';

-- ---------- Слова для назв ----------
CREATE TABLE #WA (Id INT NOT NULL PRIMARY KEY, Word NVARCHAR(40) NOT NULL);
INSERT #WA (Id, Word)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.Word
FROM (VALUES
 (N'Ніч'),(N'Місто'),(N'Повернення'),(N'Таємниця'),(N'Легенда'),(N'Шлях'),(N'Земля'),(N'Острів'),(N'Подорож'),(N'Секрет'),
 (N'Погляд'),(N'Голос'),(N'Гра'),(N'Час'),(N'Вогонь'),(N'Двері'),(N'Дім'),(N'Дорога'),(N'Історія'),(N'Меч'),
 (N'Тінь'),(N'Зоря'),(N'Брама'),(N'Клятва'),(N'Світ'),(N'Прокляття'),(N'Корона'),(N'Королівство'),(N'Сон'),(N'Мрія'),
 (N'Танець'),(N'Пісня'),(N'Битва'),(N'Обітниця'),(N'Скарб'),(N'Мандрівка'),(N'Пастка'),(N'Місія'),(N'Втеча'),(N'Полювання'),
 (N'Зустріч'),(N'Лист'),(N'Вежа'),(N'Міст'),(N'Ліс'),(N'Озеро'),(N'Гора'),(N'Сад'),(N'Храм'),(N'Ключ')
) v(Word);

CREATE TABLE #WB (Id INT NOT NULL PRIMARY KEY, Word NVARCHAR(40) NOT NULL);
INSERT #WB (Id, Word)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.Word
FROM (VALUES
 (N'Тіней'),(N'Мисливця'),(N'Героя'),(N'Короля'),(N'Дракона'),(N'Вітру'),(N'Пекла'),(N'Зірок'),(N'Океану'),(N'Минулого'),
 (N'Забуття'),(N'Свободи'),(N'Імперії'),(N'Світанку'),(N'Привидів'),(N'Любові'),(N'Долі'),(N'Півночі'),(N'Дощу'),(N'Пустелі'),
 (N'Воїнів'),(N'Мандрівника'),(N'Чаклуна'),(N'Вовків'),(N'Орла'),(N'Сонця'),(N'Місяця'),(N'Грози'),(N'Льоду'),(N'Туману'),
 (N'Спокуси'),(N'Надії'),(N'Спогадів'),(N'Таємниць'),(N'Мудреців'),(N'Лицаря'),(N'Піратів'),(N'Принцеси'),(N'Фенікса'),(N'Скелі'),
 (N'Морів'),(N'Бурі'),(N'Каменю'),(N'Левів'),(N'Дзеркал'),(N'Світла'),(N'Темряви'),(N'Вічності'),(N'Століть'),(N'Берега')
) v(Word);

DECLARE @nA INT = (SELECT COUNT(*) FROM #WA);
DECLARE @nB INT = (SELECT COUNT(*) FROM #WB);
DECLARE @Combos INT = @nA * @nB;

-- Країни (слоти = ваги: США найчастіше)
CREATE TABLE #CountrySlot (Slot INT NOT NULL PRIMARY KEY, Country NVARCHAR(100) NOT NULL);
INSERT #CountrySlot (Slot, Country)
SELECT ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, v.Country
FROM (VALUES
 (N'США'),(N'США'),(N'США'),(N'США'),(N'США'),(N'США'),
 (N'Велика Британія'),(N'Велика Британія'),(N'Франція'),(N'Франція'),
 (N'Німеччина'),(N'Україна'),(N'Україна'),(N'Італія'),(N'Іспанія'),
 (N'Канада'),(N'Польща'),(N'Японія'),(N'Південна Корея'),(N'Індія')
) v(Country);
DECLARE @nC INT = (SELECT COUNT(*) FROM #CountrySlot);

-- Жанри: 100 слотів за вагами gen.GenreWeight
CREATE TABLE #GenreSlot (Slot INT NOT NULL PRIMARY KEY, GenreID INT NOT NULL);
;WITH w AS (
    SELECT GenreID, Weight, SUM(Weight) OVER (ORDER BY GenreID ROWS UNBOUNDED PRECEDING) AS CumW
    FROM gen.GenreWeight
),
n AS (
    SELECT TOP (100) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n FROM sys.all_objects
)
INSERT #GenreSlot (Slot, GenreID)
SELECT n.n, w.GenreID
FROM n JOIN w ON n.n >= w.CumW - w.Weight AND n.n < w.CumW;

IF (SELECT COUNT(*) FROM #GenreSlot) <> 100
    THROW 51013, N'Не вдалося побудувати 100 слотів жанрів.', 1;

-- ---------- Випадкові числа (по одному набору на фільм) ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Генерація випадкових значень...';

SELECT t.n AS MovieNo,
       (CHECKSUM(NEWID()) & 2147483647) AS r1,
       (CHECKSUM(NEWID()) & 2147483647) AS r2,
       (CHECKSUM(NEWID()) & 2147483647) AS r3,
       (CHECKSUM(NEWID()) & 2147483647) AS r4,
       (CHECKSUM(NEWID()) & 2147483647) AS r5,
       (CHECKSUM(NEWID()) & 2147483647) AS r6,
       (CHECKSUM(NEWID()) & 2147483647) AS r7,
       (CHECKSUM(NEWID()) & 2147483647) AS r8,
       (CHECKSUM(NEWID()) & 2147483647) AS r9,
       (CHECKSUM(NEWID()) & 2147483647) AS r10,
       (CHECKSUM(NEWID()) & 2147483647) AS r11
INTO #M
FROM (
    SELECT TOP (@Total) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
    FROM sys.all_columns a CROSS JOIN sys.all_columns b
) t;

-- ---------- Вставка ----------
PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Вставка фільмів...';

INSERT dbo.Movies (GenreID, Title, ReleaseYear, DurationMinutes, Country, AgeRating, IMDbRating, RentalPrice, AddedDate)
SELECT
    g.GenreID,
    wa.Word + N' ' + wb.Word + CASE WHEN tt.Seq > 0 THEN N' ' + CAST(tt.Seq + 1 AS NVARCHAR(5)) ELSE N'' END,
    y.ReleaseYear,
    -- тривалість
    CASE WHEN g.GenreID = 11 THEN 70 + m.r6 % 35
         WHEN g.GenreID = 13 THEN 50 + m.r6 % 70
         ELSE 80 + m.r6 % 90 END,
    c.Country,
    -- вікове обмеження залежно від жанру
    CASE WHEN g.GenreID = 11 THEN CASE WHEN m.r8 % 3 = 2 THEN '6+' ELSE '0+' END
         WHEN g.GenreID = 12 THEN CASE WHEN m.r8 % 2 = 0 THEN '0+' ELSE '6+' END
         WHEN g.GenreID = 5  THEN CASE WHEN m.r8 % 3 = 0 THEN '16+' ELSE '18+' END
         WHEN g.GenreID IN (1, 4, 16) THEN CASE m.r8 % 3 WHEN 0 THEN '12+' WHEN 1 THEN '16+' ELSE '18+' END
         WHEN g.GenreID = 15 THEN '16+'
         ELSE CASE m.r8 % 3 WHEN 0 THEN '6+' WHEN 1 THEN '12+' ELSE '16+' END END,
    -- рейтинг IMDb: середнє двох рівномірних величин => дзвоноподібний розподіл 3.5 - 9.0
    CAST(3.5 + 5.5 * ((m.r9 % 1000) + (m.r10 % 1000)) / 2000.0 AS DECIMAL(3,1)),
    -- ціна оренди: новіші фільми дорожчі
    CAST(CASE WHEN y.ReleaseYear >= 2024 THEN 79
              WHEN y.ReleaseYear >= 2015 THEN 49
              WHEN y.ReleaseYear >= 2000 THEN 35
              ELSE 25 END + 5 * (m.r11 % 5) AS DECIMAL(10,2)),
    d.AddedDate
FROM #M m
JOIN #GenreSlot g   ON g.Slot = m.r1 % 100
JOIN #CountrySlot c ON c.Slot = m.r7 % @nC
CROSS APPLY (
    SELECT CASE WHEN m.r2 % 100 < 55 THEN 2015 + m.r3 % 12
                WHEN m.r2 % 100 < 85 THEN 2000 + m.r3 % 15
                ELSE 1975 + m.r3 % 25 END AS ReleaseYear
) y
CROSS APPLY (
    -- фільми до 2022 р.: 80% були в стартовому каталозі, 20% додано пізніше;
    -- фільми 2022+ р.: додано протягом року виходу
    SELECT CASE WHEN y.ReleaseYear <= 2021
                     THEN CASE WHEN m.r4 % 100 < 80 THEN DATEADD(DAY, m.r5 % 1095, @CatalogStart)
                               ELSE DATEADD(DAY, m.r5 % 1800, @HistoryStart) END
                ELSE DATEADD(DAY, m.r5 % CASE WHEN y.ReleaseYear = 2026 THEN 330 ELSE 350 END,
                             DATEFROMPARTS(y.ReleaseYear, 1, 15)) END AS AddedDate
) d
CROSS APPLY (
    SELECT (m.MovieNo * 1103) % @Combos AS Combo, (m.MovieNo - 1) / @Combos AS Seq
) tt
JOIN #WA wa ON wa.Id = tt.Combo % @nA
JOIN #WB wb ON wb.Id = tt.Combo / @nA
ORDER BY d.AddedDate, m.MovieNo;

-- ---------- Підсумок ----------
SELECT COUNT(*) AS MoviesCount,
       COUNT(DISTINCT Title) AS DistinctTitles,
       MIN(ReleaseYear) AS MinYear, MAX(ReleaseYear) AS MaxYear,
       MIN(AddedDate) AS FirstAdded, MAX(AddedDate) AS LastAdded
FROM dbo.Movies;

SELECT g.GenreName, COUNT(*) AS MoviesCount
FROM dbo.Movies m JOIN dbo.Genres g ON g.GenreID = m.GenreID
GROUP BY g.GenreName
ORDER BY MoviesCount DESC;

PRINT N'[' + CONVERT(VARCHAR(8), SYSDATETIME(), 108) + N'] Готово: каталог фільмів створено.';