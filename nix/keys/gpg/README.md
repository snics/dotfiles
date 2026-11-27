# Deploy signers

`deploy-signers.asc` holds the **public** keys whose signed commits a server's `fleet-apply`
accepts (see `nix/modules/darwin/server/deploy.nix`). Today that is the MacBook's commit-signing
key (`git config user.signingkey`); every commit made there is signed (`commit.gpgsign = true`).

- Rotate or add a key: `gpg --export --armor <fingerprint> >> nix/keys/gpg/deploy-signers.asc`,
  commit (signed with a key that is already listed), deploy.
- Merges done in the GitHub web UI are signed by GitHub, not by a deploy signer, so servers refuse
  them. Merge locally and push.
- Never put a private key here.
