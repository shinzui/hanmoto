ALTER TABLE hanmoto.publication_activity
    ADD COLUMN administrative boolean NOT NULL DEFAULT false,
    DROP CONSTRAINT publication_activity_kind,
    ADD CONSTRAINT publication_activity_kind CHECK (kind IN (
        'created', 'retitled', 'revision_published', 'current_moved', 'label_set',
        'revision_withdrawn', 'archived', 'restored', 'owner_transferred',
        'role_changed', 'share_created', 'share_revoked', 'erased', 'view_granted'
    ));
