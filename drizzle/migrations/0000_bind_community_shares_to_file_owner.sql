CREATE OR REPLACE FUNCTION public.validate_community_upload()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, storage
AS $$
DECLARE
  obj_size bigint;
  obj_mime text;
  allowed_exts text[] := ARRAY['pdf','docx','jpg','jpeg','png'];
  allowed_mimes text[] := ARRAY[
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'image/jpeg',
    'image/png'
  ];
  max_bytes bigint := 25 * 1024 * 1024;
BEGIN
  IF NEW.file_path IS NULL
    OR NEW.user_id IS NULL
    OR (storage.foldername(NEW.file_path))[1] IS DISTINCT FROM 'community'
    OR (storage.foldername(NEW.file_path))[2] IS DISTINCT FROM NEW.user_id::text
  THEN
    RAISE EXCEPTION 'Community file path must belong to its uploader'
      USING ERRCODE = 'check_violation';
  END IF;

  IF NEW.file_type IS NULL OR NOT (lower(NEW.file_type) = ANY(allowed_exts)) THEN
    RAISE EXCEPTION 'File type % not allowed for community uploads', NEW.file_type
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT (metadata->>'size')::bigint, metadata->>'mimetype'
    INTO obj_size, obj_mime
  FROM storage.objects
  WHERE bucket_id = 'uploads' AND name = NEW.file_path
  LIMIT 1;

  IF obj_size IS NULL THEN
    RAISE EXCEPTION 'Referenced storage object not found'
      USING ERRCODE = 'check_violation';
  END IF;

  IF obj_size > max_bytes THEN
    RAISE EXCEPTION 'File exceeds max size of 25MB'
      USING ERRCODE = 'check_violation';
  END IF;

  IF obj_mime IS NULL OR NOT (lower(obj_mime) = ANY(allowed_mimes)) THEN
    RAISE EXCEPTION 'Mime type % not allowed for community uploads', obj_mime
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN NEW;
END;
$$;

DROP POLICY IF EXISTS "Read own or published community files" ON storage.objects;
CREATE POLICY "Read own or published community files"
  ON storage.objects FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'uploads'
    AND (storage.foldername(name))[1] = 'community'
    AND (
      (storage.foldername(name))[2] = (SELECT auth.uid())::text
      OR EXISTS (
        SELECT 1
        FROM public.community_uploads cu
        WHERE cu.file_path = objects.name
          AND cu.is_public = true
          AND cu.user_id::text = (storage.foldername(objects.name))[2]
      )
    )
  );