# Demo avatars

`db/seeds/demo/05_avatars.rb` uploads every picture here as the avatar of
the account it is named after: `<username>.jpeg` for a user, `<team
path>.jpeg` for a team. To add one, drop a JPEG named after the account;
pictures of accounts that do not exist are skipped. `lib/tasks/ci_seed.rake`
also sets `jenkins-ci.jpeg` on databases seeded earlier.

| File | Account | Source |
| --- | --- | --- |
| `administrator.jpeg`, `demo-alice.jpeg`, `demo-bob.jpeg`, `demo-carol.jpeg` | super admin, demo users | project assets |
| `demo-team.jpeg` | demo team | project assets |
| `jenkins-ci.jpeg` | CI bot user `jenkins-ci` | Jenkins logo by the Jenkins project, licensed [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/); see [jenkins.io/artwork](https://www.jenkins.io/artwork/) |
