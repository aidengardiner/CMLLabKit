# Contributing

Thanks for wanting to help. Bug reports, fixes and ideas are all welcome.

## Before you start

- For anything bigger than a small fix, open an issue first to talk it through, so nobody spends time on a change that doesn't fit.
- Say which versions you used: Windows, VMware Workstation, CML and the kit itself.

## What matters in this kit

- **It has to work with a screen reader.** The kit is made by and for people who use one. Keep messages short and plain: no full file paths, no progress percentages, no walls of tool output. If a tool works, say what happened in a few words; show its full output only when it fails.
- **No secrets in files or messages.** Never print passwords, and never handle anyone's private SSH key. Users only ever paste a public key.
- **Ask before deleting.** Anything that deletes must say what it will delete and wait for the user to type Y.
- **Don't change Windows security settings from the main scripts.** The Hyper-V switch scripts in the Kit folder are run by the user, on purpose.
- **Test on a real build** where you can: prepare, build, start, Show-CmlLab.ps1, then Remove-CmlLab.ps1.

## Making a change

1. Fork the repository and make your change on a branch.
2. If you change README.md, regenerate README.html with `python -I Dev\readme_to_html.py README.md README.html`.
3. Open a pull request saying what you changed, why, and how you tested it.

## Licence

The kit is under the Apache License 2.0 (see LICENSE). Anything you contribute is under the same licence, as section 5 of the licence describes.
