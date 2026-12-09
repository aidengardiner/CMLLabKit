# Contributing

Thanks for wanting to help. Bug reports, fixes and ideas are all welcome.

## Before you start

- For anything bigger than a small fix, open an issue first to talk it through, so nobody spends time on a change that doesn't fit.
- Say which versions you used: Windows, VMware Workstation, CML and the kit itself.

## Security problems

If you find a security problem, such as a way passwords or keys could leak, please don't open a public issue. Use **Report a vulnerability** on the repository's **Security** tab instead, so it can be fixed before it's public.

## What matters in this kit

- **It has to work with a screen reader.** The kit is designed to be fully usable with one, so keep messages short and plain: no full file paths and no walls of tool output. If a tool works, say what happened in a few words; show its full output only when it fails.
- **Keep people informed during long waits, without flooding them.** Anything that takes more than a few seconds should say what it's doing before it starts. During long waits, give an occasional plain update, such as a new stage or how long it's been about once a minute, so the screen never goes silent for minutes. Never print rapid percentage counters or progress bars. Play the finishing sound (`Invoke-DoneSound`) when a long step ends or needs an answer.
- **Errors are one plain message.** Throw a sentence that says what went wrong and what to do next; each script's `catch` shows it through `Write-KitError`, without PowerShell's red detail.
- **Windows PowerShell 5.1 only.** The kit is written and tested for the PowerShell that comes with Windows, and stops in PowerShell 7 on purpose. Don't use features that only exist in 7.
- **No secrets in files or messages.** Never print passwords, and never handle anyone's private SSH key. Users only ever paste a public key.
- **Ask before deleting.** Anything that deletes must say what it will delete and wait for the user to type Y.
- **Windows security settings only change through the switch scripts, and only when the user says so.** The Hyper-V switch scripts in the Kit folder are the only place they're changed. New-CmlLab.ps1 may offer to run one, but only after explaining what it does and getting a Y.
- **Test on a real build** where you can: prepare, build, start, Show-CmlLab.ps1, then Remove-CmlLab.ps1.

## Making a change

1. Fork the repository and make your change on a branch.
2. For documentation, edit README.md only. README.html isn't kept in the repository: Build-Release.ps1 makes it for each release.
3. Open a pull request saying what you changed, why, and what you tested. Test what you can, and say plainly what you couldn't, for example because it needs a paid licence or hardware you don't have. If a feature can't be tested yet, mark it as untested in the README, as the licence feature is.

**Using AI tools is fine.** Just say in the pull request that AI helped. This kit is built with AI help too.

## Licence

The kit is under the Apache License 2.0 (see LICENSE). Anything you contribute is under the same licence, as section 5 of the licence describes.
