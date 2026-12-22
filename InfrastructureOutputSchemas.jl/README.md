# InfrastructureOutputSchemas

This package defines the format of the `outputs.json` document of a Sienna outputs artifact. The format has no vocabulary of one domain. A power, gas, or water model can use it.

The `src/` directory is generated from `schemas/outputs/infrastructure/` by `scripts/outputs_schema/generate_outputs_models.jl`. Do not edit it.

## Entry points

- `decode(T, value[, validate])` builds a `T` from parsed JSON data. It checks the value against the embedded schema unless `validate` is false. A schema violation throws `SchemaValidationError`.
- `encode(value)` reduces a generated type to JSON-ready data.

```julia
import JSON
using InfrastructureOutputSchemas

document =
    decode(InfrastructureOutputSchemas.OutputsDocument, JSON.parsefile("outputs.json"))
```

## Document facts

`created_at` needs `Z` or a UTC offset. Axis `initial_timestamp` and simulation `initial_time` are naive datetimes. They have no zone.

In the document, `models` and `axes` are arrays. Each model has a `name`. A dataset lists axis names in `axes`.

A dataset is identified by its `name`, which is unique in its model; the producer chooses it and a reader never parses it.
`path` is `/<model name>/datasets/<name>`.
`entry_type` names the producer's type for the values.
`qualifiers` are constants of the whole array with snake_case keys and string values; a reader needs them to read the values correctly.
`annotations` hold facts that only readers of one convention use; each value is a string, a number, or a boolean.

A model records which parts of its arrays hold data.
Each dataset has a status array at `/<model name>/status/datasets/<dataset name>`, and each table has one at `/<model name>/status/tables/<table name>`.
A status array is one-dimensional and holds one unsigned 8-bit `PartStatus` code (`common.json`) per part: 0 unwritten, 1 written, 2 skipped.
The parts of a dataset are the positions of its `layout.status_axis`: `execution` when the dataset has an execution axis, otherwise `time` when it has a time axis, otherwise `null`, which gives one cell for the whole array.
The parts of a table are its rows.
Only a written part holds data.

A model can list `attachments`. Each attachment names an HDF5 group `/<model name>/attachments/<attachment name>`. The schema checks the `name`, `format`, and `format_version` fields. It does not check the group contents or that names are unique; InfrastructureSystems checks the names.

Use an attachment only for data that a dataset or a table cannot hold. A dense array over the axes of the model is a dataset. A set of 1-D columns of the same length is a table. An attachment has no quantity kind and no units, and the generic reader does not read it. Each attachment format needs a reader that knows its layout.

A `time`, `execution`, or `horizon` axis has its kind as its name. A `component` axis has the `component_type` values joined with `__` as its name. If `subset` exists, the name ends with `__subset`. A `label` or `aggregate` axis has its `name` field as its name; an `aggregate` axis also takes an optional `subset`, which ends the name with `__subset`. Every column of a `component` axis stores ids. An `aggregate` axis has one row for each set of entities that has no id of its own, such as a parallel branch group; its `group` holds the row labels and the member ids, offsets, and types.

## Unit systems

| Value | Meaning | Base | `units` |
|---|---|---|---|
| `SYSTEM_BASE` | Per unit on the system base of the model | The domain convention defines the base. A kind that needs a different base gets it from the system in the artifact bundle. | `pu` |
| `COMPONENT_BASE` | Per unit on the own base of each component of the component axis | The component record in the system bundle | `pu` |
| `NATURAL_UNITS` | A physical unit | None | The unit. Not `pu`. |

## Domain names

The fields `OutputsDocument.kind`, `Model.model_type`, and `quantity_kind` are strings. The schema checks only the form of each string. The domain convention gives the permitted names.

- `kind` and `model_type` use lower snake case.
- `quantity_kind` uses the `CamelCaseName` pattern.
