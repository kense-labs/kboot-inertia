# kboot-inertia

First-class Inertia.js v2 server adapter for [**KBoot**](https://github.com/kense-labs/kboot) — the 100% Pure-K full-stack web and microservices framework for the [K programming language](https://github.com/kense-labs/klang).

## Core Capabilities

- **Module**: `kboot_inertia` (`kboot_inertia.k`) — zero custom C/C++ wrappers.
- **Inertia.js v2 Protocol**: `X-Inertia` JSON page responses, `409 Conflict` asset version reloads, `X-Inertia-Partial-Data` & `X-Inertia-Partial-Except` partial reloads, structured validation error bags, and HTML-escaped SPA root document rendering.

## Development & Testing

Mounted as a Git submodule at `packages/kboot-inertia` inside [`kense-labs/kboot`](https://github.com/kense-labs/kboot):

```bash
git clone --recursive https://github.com/kense-labs/kboot.git
cd kboot/packages/kboot-inertia
k test --locked
```

## License

MIT © Kense Labs
