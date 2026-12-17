# How outputs axes describe values

An outputs artifact holds arrays of values.
The axes of each array say what the values are about.
This page explains how the axes fit together, so that a producer picks the right layout and a reader knows what to expect.

## Datasets and axes

A model in `outputs.json` lists its axes and its datasets.
A dataset is one array with a description.
Its `axes` field lists the names of the array dimensions, in storage order.
A model describes each axis once, and its datasets share it.

```json
{"name": "ActivePowerVariable__ThermalStandard",
 "entry_type": "ActivePowerVariable",
 "axes": ["execution", "ThermalStandard", "horizon"]}
```

Each element of an axis is a row.
The value at one index of every dimension is the value for one row of each axis.

## Two families of axes

Every axis answers one of two questions.

| Family | Question                     | Kinds                             |
|:------ |:---------------------------- |:--------------------------------- |
| When   | At which time is this value? | `time`, `execution`, `horizon`    |
| What   | What is this value about?    | `component`, `label`, `aggregate` |

The when axes:

  - `time` is one continuous timeline.
    Use it for values with one timestamp per row and no solves, such as a power flow time series.
  - `execution` has one row for each solve.
    Its rows are the solve start times.
  - `horizon` has one row for each step inside one solve.
    Use it with `execution` for values that a solve writes for each step of its horizon.

The what axes need a choice.
Pick the kind by what the rows are.

| The rows are                                  | Use         |
|:--------------------------------------------- |:----------- |
| Entities, one entity per column               | `component` |
| Fixed strings that are not entities           | `label`     |
| Sets of entities that have no id of their own | `aggregate` |

An entity is a component or a supplemental attribute of the system.
A `FixedForcedOutage` is an entity, so it can be a row.
A winding of a transformer is not an entity, so it is a label.

A dataset can mix kinds.
It can have a component axis and a label axis, or two component axes.

## Every entity has an id

The system gives each entity an integer id from one shared counter.
Names can repeat across types, but ids cannot.

Every component axis column and every aggregate member stores ids.
A reader can always find the exact entity.
A writer that cannot resolve a name to an id fails.
The file does not copy facts that the system holds, such as the direction of a reserve.

A component column names a concrete entity type, without type parameters: `ThermalStandard`, `OnlineReserve`, `FixedForcedOutage`.
It never names an abstract type such as `ACBranch`.
A reader that wants a family joins the datasets that share an entry type.

A label axis holds no ids, because its rows are not entities.

## Layouts

The examples use generic names.

### One axis with several columns: reserves

A component axis can have several columns.
Each row is one tuple, such as (service, generator).
Only the tuples that exist are stored.

```json
{"kind": "component",
 "columns": [{"component_type": "OnlineReserve"}, {"component_type": "ThermalStandard"}],
 "length": 3,
 "group": "/UC/axes/OnlineReserve__ThermalStandard"}
```

The axis name is the column types joined with two underscores.
Its rows are `(Reg_Up, gen1)`, `(Reg_Up, gen2)`, and `(Spin_Up, gen1)`, each with the ids of both entities.

```json
{"name": "ActivePowerReserveVariable__ThermalStandard__Up",
 "entry_type": "ActivePowerReserveVariable",
 "axes": ["execution", "OnlineReserve__ThermalStandard", "horizon"]}
```

Reserves that go down are another dataset with other rows.
They need an axis of their own, so the name takes a `subset` suffix: `OnlineReserve__ThermalStandard__down`.

### Two component axes: outage grids

Separate axes form a grid.
The array has one dimension for each axis, and every combination has a cell.

```json
"axes": ["execution", "FixedForcedOutage", "Line", "horizon"]
```

The value at `[e, i, j, h]` is for outage `i` and line `j`.
A combination that has no value holds the fill value.

Choose between one multi-column axis and a grid by how full the combinations are.
Say 2 services and 100 generators: `Reg_Up` has 60 generators and `Spin_Up` has 20.
A two-column axis has 80 rows.
A grid has 2 × 100 = 200 cells, and 120 of them hold the fill value.
The grid is worth it when most combinations exist, or when a reader wants to slice one dimension.

### A component axis and a label axis: windings

A three-winding transformer has values for each winding.
A winding is not an entity and has no id.
A two-column component axis cannot hold it.
Use a component axis of transformers and a label axis of windings.

```json
{"kind": "component", "columns": [{"component_type": "ThreeWindingTransformer"}],
 "length": 12, "group": "/UC/axes/ThreeWindingTransformer"}
{"kind": "label", "name": "winding", "labels": ["primary", "secondary", "tertiary"]}
```

```json
"axes": ["execution", "ThreeWindingTransformer", "winding", "horizon"]
```

The value at `[e, i, w, h]` is for winding `w` of transformer `i`.
The transformer has an id, and no string packs the transformer and the winding together.

A label axis name is lower snake case.
It is not `time`, `execution`, or `horizon`.

### An aggregate axis: sets of entities

Some values are about a set of entities that has no id of its own.
An `Area` is also a set of buses, but it is a component with an id, so it goes on a component axis.
A set with no id goes on an aggregate axis.

```json
{"kind": "aggregate", "name": "branch_aggregates", "length": 3,
 "group": "/UC/axes/branch_aggregates"}
```

Each row stores:

  - a label, such as `"101_102_double_circuit"`, which a reader never parses;
  - the ids of its members;
  - the type name of each member, since one row can mix types.

A row has one or more members.

Three cases use it.

  - **A parallel branch group.**
    The group's total flow and its constraint rows are about the physical branches under it.
  - **A series chain constraint.**
    The chain is one arc, so its rating constraint and its dual belong to the chain.
    A branch name would suggest a branch that may not limit the flow.
    The variable rows of the chain stay per branch.
  - **A subnetwork.**
    The balance of a subnetwork, its slacks, and its balance dual are about its buses.
    The row label is the reference bus number, and the members are the retained buses.

```json
"axes": ["execution", "branch_aggregates", "horizon"]
```

Say subnetwork A has buses 101 to 150 with reference bus 101, and subnetwork B has buses 201 to 230.
`ActivePowerBalance__System` is on `["execution", "subnetworks", "horizon"]`.
Row `"101"` holds the ids of buses 101 to 150, and row `"201"` those of buses 201 to 230.
A bus-level dataset such as `ActivePowerBalance__ACBus` is on a component axis of buses.
A reader that joins by bus id cannot read a subnetwork total as the balance of bus 101.

A component axis holds one entity for each column in each row.
An aggregate axis is the kind whose rows hold several members.

## Datasets of the same entry type

Several datasets can share an `entry_type`.
For example, `ActivePowerVariable` can be on `ThermalStandard` and on `RenewableDispatch`.

Two datasets of one model need a way to tell them apart.
A reader never tells them apart by name.
The rule is this.
Two datasets with the same entry type, the same `qualifiers`, and the same axis signature must not share a row.

The axis signature is the axes reduced to what they describe:

  - the kind of a when axis;
  - the column types of a component axis;
  - the name of a label axis;
  - the name of an aggregate axis, without its subset.

Two datasets share a row when they share a row at every component or aggregate position.
A component row is one tuple of ids.
An aggregate row is one set of member ids.
Datasets with no component or aggregate axis must differ in entry type, qualifiers, or axis signature.
The writer and the validator check the rule.

Datasets can differ in two ways.

**They differ in rows.**
The up and down datasets of `ActivePowerReserveVariable` on `ThermalStandard` are both on `OnlineReserve__ThermalStandard` axes.
They hold different services, so their rows have different ids.
The direction is a fact about the service, and the system holds it.

**They differ in `qualifiers`.**
Qualifiers are named constants that hold for the whole array, with snake_case keys and string values.
The duals of the two `FlowRateConstraint` entries on `Line` have the same rows:

```json
{"name": "FlowRateConstraint__Line__lb", "entry_type": "FlowRateConstraint",
 "qualifiers": {"bound": "lower"}, "axes": ["execution", "Line", "horizon"]}
{"name": "FlowRateConstraint__Line__ub", "entry_type": "FlowRateConstraint",
 "qualifiers": {"bound": "upper"}, "axes": ["execution", "Line", "horizon"]}
```

A reader needs the qualifier to read the values correctly, since an upper-bound dual is not a lower-bound dual.
A reader cannot ignore qualifiers.
`annotations` hold facts that only the readers of one convention need, and a reader can ignore them.

The power convention allows these qualifier keys:

| Key                     | Values                                                                                                                   |
|:----------------------- |:------------------------------------------------------------------------------------------------------------------------ |
| `bound`                 | `lower`, `upper`                                                                                                         |
| `flow_direction`        | `from_to`, `to_from`                                                                                                     |
| `reserve_direction`     | `up`, `down`                                                                                                             |
| `reserve_scale`         | `unscaled`, `deployed`                                                                                                   |
| `reserve_side`          | `discharge`, `charge`                                                                                                    |
| `power`                 | `active`, `reactive`                                                                                                     |
| `ramp_direction`        | `up`, `down`                                                                                                             |
| `commitment_state`      | `on`, `off`                                                                                                              |
| `commitment_transition` | `start`, `stop`                                                                                                          |
| `start_stage`           | `hot`, `warm`                                                                                                            |
| `voltage`               | `angle`, `magnitude`, `real`, `imaginary`                                                                                |
| `current`               | `real`, `imaginary`, `magnitude`                                                                                         |
| `terminal`              | `from`, `to`                                                                                                             |
| `power_side`            | `output`, `input`                                                                                                        |
| `contingency`           | `generator`, `branch`                                                                                                    |
| `octagon_facet`         | `plus_plus`, `plus_minus`, `minus_plus`, `minus_minus`                                                                   |
| `sign`                  | `positive`, `negative`                                                                                                   |
| `relation`              | `definition`, `envelope`, `exclusivity`, `segment_selection`, `commitment_gate`, `interval_balance`, `operational_limit` |
| `feedforward_source`    | an entry type name, such as `ActivePowerVariable`                                                                        |
| `feedforward_target`    | an entry type name, such as `ActivePowerVariable`                                                                        |

The schema gives each key a one-line definition.
An entry type name starts with an upper-case letter and holds only letters and digits.

Two limits keep qualifiers clear.

  - A qualifier never changes units.
    Active and reactive slack get `{"power": "active"}` and `{"power": "reactive"}`, and each has its own `quantity_kind`.
  - An entity is never a qualifier.
    A dataset that is about one entity throughout puts it in a component column, the same in every row.
    Storage values for the service `Reg_Up` go on a (service, device) axis, like the reserve variables.

A constant for the whole array is a qualifier.
A dimension of the array is a label axis.
The same idea can use the same key in both places, such as `bound`.

## Values about part of one entity

A value about one part of an entity, such as a winding, uses a label axis next to the component axis, as in the windings layout above.
Do not pack the part into the entity's label, since the label would hide the entity's id.

## The eliminated-bus exception

An aggregate axis lists every member of a row.
Eliminated buses are the one exception.

In a reduced network, a retained bus's row also covers the buses that were eliminated.
An eliminated bus has no row, and it is not an aggregate member.

  - The row label is a real node.
    The retained bus follows the topology.
    Under radial reduction it is the bus that stays connected.
    Under a zero-impedance merge it is the bus that cannot be reduced, else the stronger bus type, else the from-bus.
    Buses under one row share its price.
  - Bus rows stay one to one with the retained buses.
    Price data is indexed by those buses.
    An aggregate row would not say which member is the retained bus, so a reader could not join it to the network factors.
  - The cost: a lookup of an eliminated bus finds no row, and the retained bus's balance includes the injections of its eliminated buses.

Bus-level formulations write no network-factors attachment, so for them the file does not record which buses a retained bus covers.
Under PTDF, the network-factors attachment uses the PowerNetworkMatrices factor-file layout, which holds the bus reduction map.

## Where the schema says this

The `description` of each kind in `Axis.json` says what the kind is for and when to use it.
The `qualifiers` and `annotations` fields of a dataset are in `Dataset.json`.
The power vocabulary for qualifiers is in `PowerConvention.json`.
