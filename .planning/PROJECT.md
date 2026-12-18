# PROJECT.md

## What This Is

FlowBlocks is a Godot 4 visual block coding plugin. It lets a user build block graphs, then generate a GDScript file. Phases 4B and 4C added source analysis, raw-code blocks, preserved code regions, deterministic ordering, serialization, undo/redo support, and generator integration.

Phase 4D adds the next capability: recognizing supported GDScript statements and expressions and mapping them to the correct existing FlowBlocks visual blocks. Unsupported code, and code that is too ambiguous to map safely, will be kept as raw-code blocks.

## Core Value

Convert supported GDScript statements and expressions into the correct existing FlowBlocks visual blocks, while preserving unsupported code as raw-code blocks in the correct execution order. Never sacrifice correct GDScript behavior to produce a visually complete block graph.

## Requirements

### Active

- [ ] **Phase 4D-01**: Supported GDScript statements and expressions map to the correct existing FlowBlocks visual blocks.
- [ ] **Phase 4D-02**: Unsupported, ambiguous, or partially matched GDScript maps to a raw-code block. No partial or best-effort conversion is allowed.
- [ ] **Phase 4D-03**: Raw-code blocks preserve their source text, comments, blank lines, and execution order.
- [ ] **Phase 4D-04**: Generated scripts without raw or preserved content remain byte-identical.
- [ ] **Phase 4D-05**: Each task has automated tests. Phase 4D API behavior is tested automatically; manual editor checks cover only existing Phase 4C regression behavior.
- [ ] **Phase 4D-06**: One managed function body converts with mixed supported statements, unsupported statements, comments, blank lines, and a compound statement with an unsupported child. Regeneration keeps every source item, keeps order, and passes GDScript validation.

### Out of Scope

- No source-code changes during Phase 4D planning. Phase 4D implementation will add new Phase 4D modules and tests only.
- No Phase 4E synchronization UI.
- No automatic file watching.
- No editor integration for Phase 4D conversion in this phase.
- No automatic rewrite of arbitrary GDScript into blocks.
- No whole generated file conversion. Phase 4D converts one managed function body at a time.
- No conversion when a statement has more than one possible match, a partial match, or an unsupported expression. Use a raw-code block instead.
- No new block types that are not already present in the block catalog.
- No changes to Phase 4B or Phase 4C behavior.

## Context

The repository is a Godot 4 addon project. Main areas are `addons/block_code`, `tests`, and `scripts`. The addon contains block definitions, code generation, script synchronization, raw-code support, preserved code regions, serialization, and UI.

Phase 4B added GDScript source analysis primitives. Phase 4C added raw-code blocks, preserved top-level code regions, deterministic ordering, serialization, undo/redo support, and generator support for raw and preserved regions.

## Constraints

- **Tech stack**: Godot 4.4 stable, GDScript.
- **Planning boundary**: The current work is planning and documentation only.
- **Git status**: The initial planning set is committed as `ec17f51` on `dev` and is on `origin/dev`. The final correction commit is on `dev` and is not yet pushed. Do not push more changes without a request.
- **Existing block set**: Phase 4D must reuse the existing block definitions.
- **Conservative fallback**: A match must prove token equivalence and complete source coverage. If it cannot, the source stays as a raw-code block.
- **Entry scope**: Convert one managed function body at a time.
- **Parser errors**: Return an error result with the original body source and no partial conversion.

## Key Decisions

| Decision | Rationale | Outcome |
|----------|-----------|---------|
| Exact template matching with raw fallback | Safe and deterministic | Planned |
| Reuse existing block definitions | Avoids new block types | Planned |
| Preserve exact source text for raw blocks | Keeps unsupported code executable | Planned |
| Whole-statement fallback on ambiguity or partial match | Prevents visually similar but semantically different blocks | Planned |
| Atomic compound fallback | Prevents partial conversion inside control structures | Planned |
| Token round-trip plus source coverage check | Token equality alone does not preserve comments or blank lines | Planned |
| Comment and blank-line raw representation | Keeps all source content in order | Planned |
| One managed function body per conversion call | Matches Phase 4B/4C ownership and keeps tests small | Planned |
| Small initial template set from block inventory | Avoids broad, unreliable mappings | Planned |
| Move with Keys exact eight-line sequence match | Prevents partial multiline conversion | Planned |
| Deterministic parser error result with original source | Prevents partial conversion on bad input | Planned |
| API-only conversion in Phase 4D | Keeps Phase 4E UI out of scope | Planned |
| Automated Phase 4D tests and separate manual Phase 4C regression check | No editor import path exists for Phase 4D yet | Planned |

---

*Last updated: 2026-12-18 after final design corrections*
