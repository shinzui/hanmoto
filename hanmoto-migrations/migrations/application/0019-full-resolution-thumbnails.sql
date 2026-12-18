ALTER TABLE hanmoto.revision_thumbnails
    ADD COLUMN high_resolution boolean NOT NULL DEFAULT false,
    ADD COLUMN refresh_pending boolean NOT NULL DEFAULT true;

-- Ready rows remain readable while the worker replaces their legacy captures.
UPDATE hanmoto.revision_thumbnails
SET attempts = 0, next_attempt_at = clock_timestamp()
WHERE state = 'ready';

CREATE INDEX revision_thumbnails_refresh_due
    ON hanmoto.revision_thumbnails (requested_at DESC) WHERE state = 'ready' AND refresh_pending;
