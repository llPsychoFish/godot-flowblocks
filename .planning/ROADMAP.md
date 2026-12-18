# Roadmap

## Milestone 4

### Phase 4D: GDScript-to-block template matching and conversion
**Goal:** Convert supported GDScript statements and expressions into the correct existing FlowBlocks visual blocks, while keeping unsupported or ambiguous code as raw-code blocks.
**Depends on:** Phase 4B (GDScript source analysis primitives), Phase 4C (raw-code blocks and preserved regions)
**Requirements:** Phase 4D-01, Phase 4D-02, Phase 4D-03, Phase 4D-04, Phase 4D-05, Phase 4D-06
**Plans:** 1 plan

Plans:
- [ ] `04-01-PLAN.md` — Exact template matching, conservative raw-code fallback, one-managed-function conversion, and regression tests.

**Success Criteria**:
1. Every supported simple GDScript statement or expression maps to one existing visual block.
2. Unsupported, ambiguous, or partially matched GDScript becomes a raw-code block.
3. Raw-code blocks preserve source text, comments, blank lines, and execution order.
4. Projects without raw or preserved content generate byte-identical scripts.
5. Each task has automated tests. Phase 4D API behavior is tested automatically; manual editor checks cover only existing Phase 4C regression behavior.
6. A mixed managed function body with supported statements, unsupported statements, comments, blank lines, and an unsupported compound child converts, regenerates with no lost source content, keeps order, and passes GDScript validation.
7. Move with Keys matches only the exact complete eight-line sequence as one block. A near-match stays raw as a whole window.
8. A tokenizer or parser error returns an error result with the original body source and no partial conversion.
