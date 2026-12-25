ALTER TABLE hanmoto.publication_activity
    DROP CONSTRAINT publication_activity_kind,
    ADD CONSTRAINT publication_activity_kind CHECK (kind IN (
        'created', 'retitled', 'revision_published', 'current_moved', 'label_set',
        'revision_withdrawn', 'archived', 'restored', 'owner_transferred',
        'role_changed', 'share_created', 'share_revoked', 'erased', 'view_granted',
        'associated', 'dissociated', 'analytics_changed', 'collection_changed'
    ));

CREATE TABLE hanmoto.collection_link_cleanup (
    publication_id text PRIMARY KEY,
    collection_id text NOT NULL
);
