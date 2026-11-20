-- A single receipt survives key consumption. It contains no peer or timestamp.
ALTER TABLE users ADD COLUMN olm_publication BIGINT NOT NULL DEFAULT 0,
                  ADD COLUMN olm_publication_hash BYTEA;
