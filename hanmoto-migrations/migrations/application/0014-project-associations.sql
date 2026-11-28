-- One row per associated publication. The primary key keeps a slug unique within
-- a canonical Mori project under concurrent associations; the publication key
-- keeps each publication in at most one project. Erasure deletes the row.
CREATE TABLE hanmoto.publication_associations (
    project text NOT NULL,
    slug text NOT NULL,
    publication_id text NOT NULL UNIQUE,
    associated_at timestamptz NOT NULL,
    PRIMARY KEY (project, slug)
);

ALTER TABLE hanmoto.publication_activity
    DROP CONSTRAINT publication_activity_kind,
    ADD CONSTRAINT publication_activity_kind CHECK (kind IN (
        'created', 'retitled', 'revision_published', 'current_moved', 'label_set',
        'revision_withdrawn', 'archived', 'restored', 'owner_transferred',
        'role_changed', 'share_created', 'share_revoked', 'erased', 'view_granted',
        'associated', 'dissociated'
    ));
