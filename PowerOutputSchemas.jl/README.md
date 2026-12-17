The `src/` directory is generated from `schemas/outputs/power/` by `scripts/outputs_schema/generate_outputs_models.jl`. Do not edit it.

This package is the power convention for an outputs document. The generic structure schema is in `InfrastructureOutputSchemas`. The two packages do not depend on each other.

`check_power_convention(document)` takes the parsed JSON of an `outputs.json` file. It returns `nothing` when the vocabulary fields follow the convention. It throws `SchemaValidationError` otherwise.

The convention has these lists:

- `Kind`: `single`, `simulation`, `power_flow`, `security_analysis`.
- `ModelType`: `decision`, `emulation`, `power_flow`, `security_analysis`.
- `QuantityKind`: a copy of the quantity kinds in SiennaSchemas `Core/units.json`.
- `NetworkResolution`: `nodal`, `area`, `system`. Each model must set `settings.network_resolution`.
- `AttachmentFormat`: `power_network_factors`.
- `ContainerKind`: `variables`, `aux_variables`, `parameters`, `expressions`, `duals`. Every dataset of a `decision` or `emulation` model sets `annotations.container` to one of them. The only annotation key is `container`.
- Qualifier keys and values. `bound`: `lower`, `upper`. `flow_direction`: `from_to`, `to_from`. `reserve_direction`: `up`, `down`. `reserve_scale`: `unscaled`, `deployed`. `reserve_side`: `discharge`, `charge`. `power`: `active`, `reactive`. `ramp_direction`: `up`, `down`. `commitment_state`: `on`, `off`. `commitment_transition`: `start`, `stop`. `start_stage`: `hot`, `warm`. `voltage`: `angle`, `magnitude`, `real`, `imaginary`. `current`: `real`, `imaginary`, `magnitude`. `terminal`: `from`, `to`. `power_side`: `output`, `input`. `contingency`: `generator`, `branch`. `octagon_facet`: `plus_plus`, `plus_minus`, `minus_plus`, `minus_minus`. `sign`: `positive`, `negative`. `relation`: `definition`, `envelope`, `exclusivity`, `segment_selection`, `commitment_gate`, `interval_balance`, `operational_limit`. `feedforward_source` and `feedforward_target`: an entry type name that matches `^[A-Z][A-Za-z0-9]*$`.
