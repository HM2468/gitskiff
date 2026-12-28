# System administration

The system administration dashboard is at `/admin` on the GitSkiff web host.
For a production instance at `https://git.example.com`, open
`https://git.example.com/admin`. For a local instance served at
`http://gitskiff.test`, open `http://gitskiff.test/admin`.

Sign in with a super-admin account or an account with access to at least one
system administration panel. Team ownership and repository administration
permissions are separate from system administration. Each panel checks its
own permission, and a 404 can indicate that the signed-in account lacks
access. For the initial super-admin account, see
[Seeded accounts](../../README.md#seeded-accounts).

## Administration panels

| Path | Operations |
| --- | --- |
| `/admin/users` | Create and edit user accounts, manage admin panel permissions, block or activate accounts. |
| `/admin/repos` | Inspect repositories, change visibility, archive, transfer, or delete repositories. |
| `/admin/teams` | List teams and change team ownership. |
| `/admin/system_settings` | Manage instance settings and send a test email. |
| `/admin/sidekiq` | Open the Sidekiq console to inspect background jobs and queues. |
