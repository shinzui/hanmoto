ALTER TABLE hanmoto.share_links
    ADD COLUMN created_at timestamptz,
    ADD COLUMN revoked_at timestamptz;

UPDATE hanmoto.share_links AS link SET created_at = fact.recorded_at
FROM hanmoto.share_facts AS fact
WHERE fact.share_id = link.share_id AND fact.kind = 'created';

UPDATE hanmoto.share_links AS link SET revoked_at = fact.recorded_at
FROM hanmoto.share_facts AS fact
WHERE fact.share_id = link.share_id AND fact.kind = 'revoked';

UPDATE hanmoto.share_links AS link
SET revoked_at = COALESCE((
    SELECT (p.state->>'lastChangedAt')::timestamptz FROM hanmoto.publication_state AS p
    WHERE p.publication_id = link.publication_id AND p.state->>'status' = 'Erased'
), link.expires_at)
WHERE link.status = 'revoked' AND link.revoked_at IS NULL;

ALTER TABLE hanmoto.share_links ADD CONSTRAINT share_links_created_when_active
    CHECK (status <> 'active' OR created_at IS NOT NULL);

CREATE INDEX share_links_listing
    ON hanmoto.share_links (publication_id, created_at DESC, share_id ASC)
    WHERE created_at IS NOT NULL AND status <> 'pending';
