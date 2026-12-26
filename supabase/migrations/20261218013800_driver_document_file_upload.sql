begin;
-- Keep the private bucket, authenticated policies, 10 MiB cap, and audited
-- registration RPC. A TODA admin may only insert or view within their scope.
alter policy driver_documents_photos_insert_admin on storage.objects
with check (
  bucket_id = 'driver-documents' and (
    public.is_admin((select auth.uid()))
    or exists (
      select 1 from public.driver_profiles d
      where d.id::text = (storage.foldername(objects.name))[1]
        and public.has_admin_scope((select auth.uid()), d.toda_zone_id)
    )
  )
);

alter policy driver_documents_photos_select_own_or_admin on storage.objects
using (
  bucket_id = 'driver-documents' and (
    (storage.foldername(objects.name))[1] = (select auth.uid())::text
    or public.is_admin((select auth.uid()))
    or exists (
      select 1 from public.driver_profiles d
      where d.id::text = (storage.foldername(objects.name))[1]
        and public.has_admin_scope((select auth.uid()), d.toda_zone_id)
    )
  )
);

do $$
begin
  update storage.buckets
     set allowed_mime_types = array['image/*', 'application/pdf']
   where id = 'driver-documents' and not public
     and file_size_limit = 10 * 1024 * 1024
     and allowed_mime_types in (
       array['image/*'], array['image/*','application/pdf']
     );
  if not found then
    raise exception 'Unexpected driver document bucket settings';
  end if;
end
$$;
commit;
