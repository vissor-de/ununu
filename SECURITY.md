# Security policy

Ununu removes files from people's Macs, so a security problem here can cost someone their data. Thank you for reporting one privately.

## How to report

Use GitHub's private vulnerability reporting: open https://github.com/vissor-de/ununu/security, choose **Report a vulnerability**, and describe the problem. Only the maintainers can read the report.

Never report a security problem in a public issue, discussion or pull request.

A good report says:

- what Ununu did, or could be made to do, and on which version of Ununu and macOS;
- the steps, rule or files that cause it;
- what data could be removed or exposed.

## What counts

Anything that could make Ununu remove, change or expose data it should not. For example:

- a rule, or a combination of rules, that selects personal files, files a user edited, or anything on the never-touched list;
- a way past the safety guard, the deny list, the in-use checks or the command allowlist;
- a way to make Ununu run a command or program other than the exact allowlisted commands;
- a symlink, rename or timing trick that redirects a Trash move, a delete or Put back;
- a way to get an unsigned or older rules file accepted;
- anything that sends information about a user's files or Mac off the Mac.

A rule that is too cautious, a wrong size or a confusing text is a normal bug: please open an [issue](https://github.com/vissor-de/ununu/issues) for it.

## What to expect

- We confirm that we received your report within 7 days.
- We tell you what we found and what we plan to do within 30 days.
- A fix for a problem that can remove data ships in a new version as soon as it is ready. Once rule updates arrive in a later version, rules can also be fixed without a new app version.
- We credit you in the release notes, unless you would rather not be named.

Please give us a reasonable time to fix the problem before you share details publicly.

## Supported versions

Only the latest version of Ununu and the latest rules file receive security fixes.
