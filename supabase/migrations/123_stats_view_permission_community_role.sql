-- Usage Stats admin page: new permission stats.view, held by manager and by a new
-- role, community (the person responsible for growing and keeping the user base;
-- sees usage stats only).
insert into zz_admin_roles (role, description) values
  ('community', 'Usage stats (growing and keeping the user base)')
on conflict do nothing;

insert into zz_admin_role_permissions (role, permission) values
  ('manager', 'stats.view'),
  ('community', 'stats.view')
on conflict do nothing;
