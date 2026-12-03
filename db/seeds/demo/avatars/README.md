# Demo avatars

`db/seeds/demo/05_avatars.rb` uploads every picture here as the avatar of
the account it is named after: `<username>.jpeg` for a user, `<team
path>.jpeg` for a team. To add one, drop a JPEG named after the account;
pictures of accounts that do not exist are skipped.

| File | Account | Source |
| --- | --- | --- |
| `demo-admin.jpeg`, `demo-alice.jpeg`, `demo-bob.jpeg`, `demo-carol.jpeg`, `demo-dave.jpeg` | super admin and demo users | AI-generated artwork — no copyright restrictions, free to use |
| `demo-eve.jpeg` | demo user `demo-eve` | AI-generated artwork (Doubao) — the generator's corner watermark was covered with the plain background before the resize; no copyright restrictions, free to use |
| `demo-team.jpeg` | demo team | Gitskiff logo, AI-assisted design — project's own artwork, free to use |
| `demo-jenkins.jpeg` | demo user `demo-jenkins`; also set on the CI bot `jenkins-ci` by `lib/tasks/ci_seed.rake` | Jenkins logo by the Jenkins project, licensed [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/); see [jenkins.io/artwork](https://www.jenkins.io/artwork/) |
