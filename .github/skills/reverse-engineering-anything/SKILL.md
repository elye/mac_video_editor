---
name: reverse-engineering-anything
description: 'Reverse engineer an authorized application, website, protocol, file format, or workflow into an independently implemented, extensible system. Use when asked to reverse engineer anything, recreate observable behavior, discover feature parity, or document a black-box system.'
argument-hint: 'Target, authorized evidence, desired platform, must-have behaviors'
user-invocable: true
---

# Reverse Engineering Anything

Reconstruct observable contracts from evidence, not assumptions. Produce an independent implementation and explicitly disclose gaps.

## Procedure

1. Establish the target, authorization, platform, inputs, outputs, and first-release scope. Inspect local tooling before choosing a stack. Ask only questions that change implementation decisions.
2. Collect the smallest relevant evidence: public documentation, authorized source, screenshots, sample files, or directly observed behavior. Cite sources and distinguish observed facts, documented behavior, inferences, and unverified assumptions. Do not claim access to an application that was not inspected.
3. Respect ownership and access boundaries. Do not copy proprietary source, branding, media, or templates; circumvent DRM, authentication, or licensing; or extract secrets. Use original UI and fixtures. Stop and clarify when authorization is unclear.
4. Build a behavior inventory: input, action, observable output, failure cases, and confidence. Select one controlling subsystem and write a falsifiable hypothesis plus its cheapest discriminating check.
5. Record the inventory, architectural decisions, and accepted exclusions in a concise repository document. Separate implemented, tested, partial, and deferred behaviors. Never equate a screenshot or successful compile with functional parity.
6. Implement a small vertical slice first. Use proven domain engines rather than recreating codecs, parsers, cryptography, or physics. Run the focused check immediately after the first substantive edit, then iterate.
7. Separate domain state, platform adapters, rendering, and UI. Persist versioned data. Add extension points only at real variation boundaries and demonstrate one built-in extension.
8. Validate real inputs and outputs, including malformed inputs, boundaries, save/reopen, cancellation, and failure recovery where applicable. Compare the result with the recorded behavior inventory. Keep tests deterministic and use original or clearly licensed fixtures.
9. Deliver local run instructions, evidence and limitations, tested behaviors, extension instructions, and a prioritized roadmap. State exactly what was and was not executed. Never imply full parity without supporting evidence.

## Deliverables

- Runnable independent implementation with focused regression tests.
- Evidence-backed feature inventory and explicit parity gaps.
- Documented local development and extension workflow.
- Validation results separating automated tests, manual observations, and unverified claims.T