# Contributing

The code belongs to Pearson Media LLC and is maintained by its team. Bug reports are welcome. Please open an issue before a
pull request, since outside code can't be merged without an agreement on its rights.

## Making a change

1. Branch from `main`.
2. If the change touches a plan limit, the sync protocol, a route or a link, edit
   [docs/platform-contract.md](docs/platform-contract.md) first and change every side in the same pull request.
3. Add a test that fails without the change.
4. Run the checks for the parts you touched ([README.md](README.md#run-it-locally)). CI runs the same ones.
5. Open a pull request and fill in the template.

Commit subjects are imperative and say what changed. Stories from `prd.json` use `feat: [Story ID] - [Title]`.

## Rules that aren't obvious

- **Migrations** only add, and are never edited after they've been applied anywhere. Older app versions keep talking to the new
  schema, so a column can go only when no supported version uses it.
- **Room**: raise the database version, write the migration, and commit the exported JSON in `android/app/schemas/`.
- **SwiftData**: add a schema version and a migration stage in `LastLogged/Models/SchemaVersions.swift`.
- **Text people see** goes in `strings.xml` on Android and is localizable on iOS. Scripts check both.
- **Secrets** never go in the repository, not even in a test. New configuration gets a line in the `.env.example` or
  `*.example` file and in DEPLOYMENT.md; CI compares them.
- **Workflows**: pin actions to a commit SHA with the version in a comment, and pass `${{ }}` values through `env`.
- **Privacy**: new data collected or sent means updating the privacy policy, `store-listing/app-privacy.md` and
  `PrivacyInfo.xcprivacy` together. Never send a tracker name or note to analytics or crash reporting.
- **Store copy** must be true of the shipped app. Each claim has a row in `store-listing/claims.md`.

## Versions

One tag, `vX.Y.Z`, releases both apps. Add your change to the *Unreleased* part of [CHANGELOG.md](CHANGELOG.md).
