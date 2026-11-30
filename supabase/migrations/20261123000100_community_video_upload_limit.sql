-- The Storage API enforces the bucket ceiling on new uploads, including
-- resumable uploads. Existing objects and attachment metadata stay unchanged.
-- Image uploads retain their existing, stricter 15 MiB policy.
update storage.buckets
set file_size_limit = 26214400 -- 25 MiB
where id = 'community-media';
