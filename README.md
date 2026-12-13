# kboot-inertia

Part of [**KBoot**](https://github.com/kense-labs/kboot) — the full-stack DDD web framework for the [K programming language](https://github.com/kense-labs/klang) (inspired by Laravel for Rust).

## Overview

- **Module**: `kboot_inertia` (`kboot_inertia.k`)
- **Description**: First-class Inertia.js v2 server adapter for KBoot (`X-Inertia`, `409 Conflict` version reload, `X-Inertia-Partial-Data` & `X-Inertia-Partial-Except`, validation error bags, and escaped HTML SPA shell).

## Development & Testing

This repository is mounted as a Git submodule at `packages/kboot-inertia` inside [`kense-labs/kboot`](https://github.com/kense-labs/kboot):

```bash
git clone --recursive https://github.com/kense-labs/kboot.git
cd kboot/packages/kboot-inertia
k test --locked
```

## License

MIT © Kense Labs
