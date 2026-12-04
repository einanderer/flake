# NixOS Flake

NixOS and Home Manager configuration for the hosts `amateur`, `trolllollo`,
`bettenlager`, `tentacle` and `server` (inactive, see the host table in
[AGENTS.md](AGENTS.md)).

## Start here

- [docs/infrastructure_overview.md](docs/infrastructure_overview.md): hosts, network, repository layout, module tree.
- [AGENTS.md](AGENTS.md): operating rules for agents and humans (deploy, secrets, commits).
- [docs/deployment.md](docs/deployment.md): how a configuration reaches each host.
- [docs/](docs/): hardware notes, AI stack, self-admin MCP.

## Development

```sh
nix develop      # dev shell: sops, ssh-to-age, nixos-anywhere, treefmt, pre-commit
nix fmt          # format via treefmt
nix flake check  # evaluate all checks
```

## License

See [LICENSE](LICENSE).
