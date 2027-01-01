# ui.render_plan

Pure, zero-FFI ordered, device-independent render pass graph and external texture lease tracker (`namespace ui.render_plan`; `caps: []`). Tracks strictly backward pass dependencies, texture generations, and fences without crossing platform handles into the port.

## Key files

- `package.stelc` — package manifest
- `contract.stelc` - public `RenderPlan`, `Pass`, `PassId`, `PlanError`, and `LeaseTracker` API
  (backed by `gpu.LeaseTracker`, using `gpu.ResourceId` and `gpu.Fence` directly)
- `plan.stelc` - pass-graph validation and zero-allocation submission scratch internals
- `plan_tests.stelc` — unit tests

## Check & test

```sh
stelc check pkg/ui/render_plan/
stelc test pkg/ui/render_plan/
```
