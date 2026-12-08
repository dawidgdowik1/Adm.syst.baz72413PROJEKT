-- ============================================================================
-- 1. ROLE BAZODANOWE (RBAC - zasada najmniejszych uprawnien)
-- ============================================================================
CREATE ROLE voting_admin WITH LOGIN PASSWORD 'AdminHaslo123!' CREATEDB;
CREATE ROLE voting_app WITH LOGIN PASSWORD 'AppHaslo123!';
CREATE ROLE voting_analyst WITH LOGIN PASSWORD 'AnalystHaslo123!';

-- ============================================================================
-- 2. UTWORZENIE BAZY DANYCH
-- ============================================================================
CREATE DATABASE voting_db OWNER voting_admin;

\c voting_db

-- ============================================================================
-- 3. STRUKTURA TABEL, PARTYCJONOWANIE ZAKRESOWE I INDEKSY B-TREE
-- ============================================================================

-- Slownik nominowanych zawodnikow
CREATE TABLE candidates (
    id SERIAL PRIMARY KEY,
    full_name VARCHAR(100) NOT NULL,
    position VARCHAR(50) NOT NULL,
    jersey_number INT NOT NULL CHECK (jersey_number BETWEEN 1 AND 99),
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

-- Partycjonowana tabela glowna glosow (Range Partitioning wg voted_at)
CREATE TABLE votes (
    id BIGINT GENERATED ALWAYS AS IDENTITY,
    candidate_id INT NOT NULL REFERENCES candidates(id),
    voter_session VARCHAR(64) NOT NULL,
    voted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (id, voted_at),
    UNIQUE (voter_session, voted_at)
) PARTITION BY RANGE (voted_at);

CREATE TABLE votes_2026_12_w1 PARTITION OF votes
    FOR VALUES FROM ('2026-12-01 00:00:00+00') TO ('2026-12-08 00:00:00+00');

CREATE TABLE votes_2026_12_w2 PARTITION OF votes
    FOR VALUES FROM ('2026-12-08 00:00:00+00') TO ('2026-12-15 00:00:00+00');

CREATE TABLE votes_2026_12_w3 PARTITION OF votes
    FOR VALUES FROM ('2026-12-15 00:00:00+00') TO ('2027-01-01 00:00:00+00');

CREATE TABLE votes_default PARTITION OF votes DEFAULT;

-- Indeksy B-Tree wspomagajace wyszukiwanie i agregacje
CREATE INDEX idx_votes_candidate_id ON votes (candidate_id);
CREATE INDEX idx_votes_voted_at ON votes (voted_at);

-- ============================================================================
-- 4. MECHANIZM AUDYTU (TABELA AUDIT_LOG + WYZWALACZE PL/pgSQL)
-- ============================================================================
CREATE TABLE audit_log (
    id BIGSERIAL PRIMARY KEY,
    table_name TEXT NOT NULL,
    operation TEXT NOT NULL,
    changed_by TEXT NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    old_data JSONB,
    new_data JSONB
);

CREATE OR REPLACE FUNCTION fn_audit_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    IF (TG_OP = 'DELETE') THEN
        INSERT INTO audit_log (table_name, operation, changed_by, old_data)
        VALUES (TG_TABLE_NAME, TG_OP, session_user, to_jsonb(OLD));
        RETURN OLD;
    ELSIF (TG_OP = 'UPDATE') THEN
        INSERT INTO audit_log (table_name, operation, changed_by, old_data, new_data)
        VALUES (TG_TABLE_NAME, TG_OP, session_user, to_jsonb(OLD), to_jsonb(NEW));
        RETURN NEW;
    ELSIF (TG_OP = 'INSERT') THEN
        INSERT INTO audit_log (table_name, operation, changed_by, new_data)
        VALUES (TG_TABLE_NAME, TG_OP, session_user, to_jsonb(NEW));
        RETURN NEW;
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_audit_candidates
    AFTER INSERT OR UPDATE OR DELETE ON candidates
    FOR EACH ROW EXECUTE FUNCTION fn_audit_changes();

CREATE TRIGGER trg_audit_votes_tamper
    AFTER UPDATE OR DELETE ON votes
    FOR EACH ROW EXECUTE FUNCTION fn_audit_changes();

-- ============================================================================
-- 5. WIDOK ANALITYCZNY (IZOLACJA DANYCH SESJI KIBICOW)
-- ============================================================================
CREATE VIEW v_voting_results AS
SELECT
    c.id,
    c.full_name,
    c.position,
    c.jersey_number,
    COUNT(v.id) AS total_votes
FROM candidates c
LEFT JOIN votes v ON v.candidate_id = c.id
WHERE c.is_active = TRUE
GROUP BY c.id, c.full_name, c.position, c.jersey_number
ORDER BY total_votes DESC;

-- ============================================================================
-- 6. NADANIE UPRAWNIEN RBAC
-- ============================================================================
ALTER TABLE candidates OWNER TO voting_admin;
ALTER TABLE votes OWNER TO voting_admin;
ALTER TABLE audit_log OWNER TO voting_admin;
ALTER VIEW v_voting_results OWNER TO voting_admin;

GRANT CONNECT ON DATABASE voting_db TO voting_app, voting_analyst;
GRANT USAGE ON SCHEMA public TO voting_app, voting_analyst;

GRANT SELECT ON candidates TO voting_app;
GRANT INSERT ON votes TO voting_app;
GRANT SELECT ON v_voting_results TO voting_analyst;

-- ============================================================================
-- 7. DANE POCZATKOWE (SLOWNIK NOMINOWANYCH PILKARZY)
-- ============================================================================
INSERT INTO candidates (full_name, position, jersey_number) VALUES
    ('Robert Lewandowski', 'Napastnik', 9),
    ('Piotr Zielinski', 'Pomocnik', 10),
    ('Jakub Kiwior', 'Obronca', 14),
    ('Nicola Zalewski', 'Pomocnik', 21);