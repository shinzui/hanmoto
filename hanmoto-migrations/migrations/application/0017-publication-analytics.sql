CREATE TABLE hanmoto.publication_analytics (
    publication_id text PRIMARY KEY REFERENCES hanmoto.publication_state (publication_id),
    enabled boolean NOT NULL,
    changed_at timestamptz NOT NULL,
    enabled_confirmed_at timestamptz,
    CHECK (enabled OR enabled_confirmed_at IS NULL)
);

ALTER TABLE hanmoto.publication_activity
    DROP CONSTRAINT publication_activity_kind,
    ADD CONSTRAINT publication_activity_kind CHECK (kind IN (
        'created', 'retitled', 'revision_published', 'current_moved', 'label_set',
        'revision_withdrawn', 'archived', 'restored', 'owner_transferred',
        'role_changed', 'share_created', 'share_revoked', 'erased', 'view_granted',
        'associated', 'dissociated', 'analytics_changed'
    ));
