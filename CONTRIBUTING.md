# Contributing to Clarify

Thanks for helping make Clarify better. Bug reports, ideas and pull requests are all welcome.

## Report a bug or ask for a feature

- Open an issue with the [bug report or feature request form](https://github.com/lucasvu1302/clarify/issues/new/choose). Search the open issues first.
- Found a security problem? Report it privately, as [SECURITY.md](SECURITY.md) explains, never in a public issue.

## Make a change

1. For anything bigger than a small fix, open an issue first so we can agree on the approach.
2. Fork the repository and branch from `develop`. `main` holds only releases.
3. Build and run with `make run`. [Developing Clarify](docs/development.md) lists what you need and every `make` command.
4. Run `make format`, then `make check`. CI runs the same checks on your pull request.
5. Open the pull request against `develop` and fill in its checklist.

## House rules

- **Commits** follow [Conventional Commits](https://www.conventionalcommits.org): `feat:`, `fix:`, `docs:`, `ci:`, `chore:` …
- **Interface text** is English in the code, with its Vietnamese translation in the same change: run `make strings`, then translate each new key.
- **Changes users can see** get a line under `## [Unreleased]` in [CHANGELOG.md](CHANGELOG.md).
- **No new dependency**, whether a package, a framework or a tool, before we agree on it in an issue. Clarify is written with Apple's frameworks only.
- **Nothing is deleted outright.** What Clarify removes goes to the Trash, and only what the user ticked. A change to scanning or removing needs tests, on fake folders, that show this still holds.
- **Clarify stays its own.** No code, picture or name copied from another app.
- Read [the architecture](docs/architecture.md) and [the decisions](DECISIONS.md) before changing how the modules fit together.

## License

By contributing, you agree that your contributions are available under the [MIT License](LICENSE), like the rest of Clarify's code.

Everyone who takes part follows the [Code of Conduct](CODE_OF_CONDUCT.md).
