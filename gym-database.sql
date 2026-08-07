-- =====================================================================
--  Gym Management System - Database Schema
--  Tables: Plans, Trainers, Members, Attendance
--  Includes: Member Registration Procedure + Attendance Report Queries
--  Dialect: MySQL / MariaDB syntax (works with minor tweaks on SQL Server / PostgreSQL)
-- =====================================================================

CREATE DATABASE IF NOT EXISTS GymDB;
USE GymDB;

-- ---------------------------------------------------------------------
-- 1) TABLES
-- ---------------------------------------------------------------------

-- Subscription plans offered by the gym
CREATE TABLE Plans (
    PlanID          INT AUTO_INCREMENT PRIMARY KEY,
    PlanName        VARCHAR(50)     NOT NULL,
    DurationDays    INT             NOT NULL,          -- e.g. 30, 90, 365
    Price           DECIMAL(10,2)   NOT NULL,
    Description     VARCHAR(255)
);

-- Gym trainers
CREATE TABLE Trainers (
    TrainerID       INT AUTO_INCREMENT PRIMARY KEY,
    FullName        VARCHAR(100)    NOT NULL,
    Specialization  VARCHAR(100),
    Phone           VARCHAR(20),
    Email           VARCHAR(100)
);

-- Gym members
CREATE TABLE Members (
    MemberID        INT AUTO_INCREMENT PRIMARY KEY,
    MemberCode       VARCHAR(20)    NOT NULL UNIQUE,    -- e.g. M-1001
    FullName        VARCHAR(100)    NOT NULL,
    Phone           VARCHAR(20)     NOT NULL,
    Email           VARCHAR(100),
    PlanID          INT             NOT NULL,
    TrainerID       INT,
    JoinDate        DATE            NOT NULL,
    ExpiryDate      DATE            NOT NULL,
    Status          VARCHAR(20)     DEFAULT 'Active',   -- Active / Expiring / Expired
    CONSTRAINT fk_member_plan    FOREIGN KEY (PlanID)    REFERENCES Plans(PlanID),
    CONSTRAINT fk_member_trainer FOREIGN KEY (TrainerID) REFERENCES Trainers(TrainerID)
);

-- Attendance log (check-ins)
CREATE TABLE Attendance (
    AttendanceID    INT AUTO_INCREMENT PRIMARY KEY,
    MemberID        INT             NOT NULL,
    CheckInDate     DATE            NOT NULL,
    CheckInTime     TIME            NOT NULL,
    CONSTRAINT fk_attendance_member FOREIGN KEY (MemberID) REFERENCES Members(MemberID)
);

-- ---------------------------------------------------------------------
-- 2) SAMPLE DATA
-- ---------------------------------------------------------------------

INSERT INTO Plans (PlanName, DurationDays, Price, Description) VALUES
('شهري',      30,  350.00, 'اشتراك شهري - دخول غير محدود'),
('ربع سنوي',  90,  900.00, '٣ أشهر + جلستين تدريب شخصي'),
('سنوي',      365, 3200.00,'اشتراك سنوي كامل + خصم على المكملات');

INSERT INTO Trainers (FullName, Specialization, Phone, Email) VALUES
('أحمد سامي', 'تضخيم عضلي', '01001112223', 'ahmed@iron.gym'),
('مريم عادل', 'كارديو ولياقة', '01112223334', 'mariam@iron.gym');

-- ---------------------------------------------------------------------
-- 3) PROCEDURE: Member Registration
--    Registers a new member, auto-generates the member code,
--    and calculates the expiry date from the chosen plan's duration.
-- ---------------------------------------------------------------------

DELIMITER $$

CREATE PROCEDURE RegisterMember (
    IN  p_FullName   VARCHAR(100),
    IN  p_Phone      VARCHAR(20),
    IN  p_Email      VARCHAR(100),
    IN  p_PlanID     INT,
    IN  p_TrainerID  INT,
    IN  p_JoinDate   DATE,
    OUT p_NewMemberID INT
)
BEGIN
    DECLARE v_Duration INT;
    DECLARE v_ExpiryDate DATE;
    DECLARE v_NextSeq INT;
    DECLARE v_Code VARCHAR(20);

    -- Get the plan duration
    SELECT DurationDays INTO v_Duration FROM Plans WHERE PlanID = p_PlanID;

    IF v_Duration IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid PlanID';
    END IF;

    -- Compute expiry date
    SET v_ExpiryDate = DATE_ADD(p_JoinDate, INTERVAL v_Duration DAY);

    -- Generate a sequential member code, e.g. M-1001, M-1002 ...
    SELECT COALESCE(MAX(MemberID), 1000) + 1 INTO v_NextSeq FROM Members;
    SET v_Code = CONCAT('M-', v_NextSeq);

    INSERT INTO Members (MemberCode, FullName, Phone, Email, PlanID, TrainerID, JoinDate, ExpiryDate, Status)
    VALUES (v_Code, p_FullName, p_Phone, p_Email, p_PlanID, p_TrainerID, p_JoinDate, v_ExpiryDate, 'Active');

    SET p_NewMemberID = LAST_INSERT_ID();
END $$

DELIMITER ;

-- Example call:
-- CALL RegisterMember('كريم منصور', '01234567890', 'karim@mail.com', 1, 1, CURDATE(), @newId);
-- SELECT @newId;

-- ---------------------------------------------------------------------
-- 4) PROCEDURE: Nightly status refresh (Active / Expiring / Expired)
--    Can be scheduled as a daily EVENT to flag renewals automatically.
-- ---------------------------------------------------------------------

DELIMITER $$

CREATE PROCEDURE RefreshMemberStatus()
BEGIN
    UPDATE Members
    SET Status = CASE
        WHEN ExpiryDate < CURDATE() THEN 'Expired'
        WHEN ExpiryDate <= DATE_ADD(CURDATE(), INTERVAL 7 DAY) THEN 'Expiring'
        ELSE 'Active'
    END;
END $$

DELIMITER ;

-- ---------------------------------------------------------------------
-- 5) SQL QUERIES: Attendance Reports
-- ---------------------------------------------------------------------

-- 5.1 Daily attendance count (how many check-ins happened each day)
SELECT
    CheckInDate,
    COUNT(*) AS TotalCheckIns
FROM Attendance
GROUP BY CheckInDate
ORDER BY CheckInDate DESC;

-- 5.2 Attendance report per member (total visits, first & last visit)
SELECT
    m.MemberID,
    m.FullName,
    COUNT(a.AttendanceID)      AS TotalVisits,
    MIN(a.CheckInDate)         AS FirstVisit,
    MAX(a.CheckInDate)         AS LastVisit
FROM Members m
LEFT JOIN Attendance a ON a.MemberID = m.MemberID
GROUP BY m.MemberID, m.FullName
ORDER BY TotalVisits DESC;

-- 5.3 Attendance report for a specific date range
SELECT
    m.FullName,
    a.CheckInDate,
    a.CheckInTime
FROM Attendance a
JOIN Members m ON m.MemberID = a.MemberID
WHERE a.CheckInDate BETWEEN '2026-08-01' AND '2026-08-07'
ORDER BY a.CheckInDate, a.CheckInTime;

-- 5.4 Members who did NOT attend in the last 14 days (inactive/at-risk members)
SELECT m.MemberID, m.FullName, m.Phone
FROM Members m
WHERE m.MemberID NOT IN (
    SELECT DISTINCT MemberID FROM Attendance
    WHERE CheckInDate >= DATE_SUB(CURDATE(), INTERVAL 14 DAY)
);

-- 5.5 Subscription renewal alerts - members expiring within the next 7 days
SELECT
    m.FullName,
    m.Phone,
    p.PlanName,
    m.ExpiryDate,
    DATEDIFF(m.ExpiryDate, CURDATE()) AS DaysLeft
FROM Members m
JOIN Plans p ON p.PlanID = m.PlanID
WHERE m.ExpiryDate BETWEEN CURDATE() AND DATE_ADD(CURDATE(), INTERVAL 7 DAY)
ORDER BY m.ExpiryDate ASC;

-- 5.6 Busiest hour of the day across all check-ins
SELECT
    HOUR(CheckInTime) AS HourOfDay,
    COUNT(*)           AS CheckIns
FROM Attendance
GROUP BY HOUR(CheckInTime)
ORDER BY CheckIns DESC;

-- 5.7 Trainer workload - number of members assigned to each trainer
SELECT
    t.FullName        AS TrainerName,
    COUNT(m.MemberID) AS AssignedMembers
FROM Trainers t
LEFT JOIN Members m ON m.TrainerID = t.TrainerID
GROUP BY t.TrainerID, t.FullName
ORDER BY AssignedMembers DESC;
