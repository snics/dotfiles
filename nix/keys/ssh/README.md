# Fleet SSH public keys

Put one OpenSSH public key in each `nix/keys/ssh/<user>/*.pub` file. `<user>` is the macOS
short name from `nix/hosts/hosts.toml`. Each key authorizes login as that user on every
server configured with that name.

Use `just fleet-key` to add a public key. Commit only the `.pub` files and keep the
private keys on the client.

Servers enable SSH and allow only the configured user. Once that user has a fleet key,
SSH disables password and keyboard-interactive authentication. With an empty key
directory, password authentication remains available and evaluation warns how to add a key.
