or_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
or_key = PA.VariableName("ActivePowerVariable__ThermalStandard")
or_labels = _fixture_labels(or_sys, PSY.ThermalStandard)
or_steps = [(1, 1), (1, 2), (2, 1), (2, 2)]
or_v(name, e, c, h) = _fixture_value(name, e, c, h) * FIXTURE_BASE_POWER

@testset "a key built from types has IOM's dataset name" begin
    cases = [
        (PA.VariableName(IOM.ActivePowerVariable, PSY.ThermalStandard),
            IOM.VariableKey(IOM.ActivePowerVariable, PSY.ThermalStandard),
            "ActivePowerVariable__ThermalStandard"),
        (PA.AuxVariableName(POM.TimeDurationOn, PSY.ThermalStandard),
            IOM.AuxVarKey(POM.TimeDurationOn, PSY.ThermalStandard),
            "TimeDurationOn__ThermalStandard"),
        (PA.ParameterName(IOM.ActivePowerTimeSeriesParameter, PSY.PowerLoad),
            IOM.ParameterKey(IOM.ActivePowerTimeSeriesParameter, PSY.PowerLoad),
            "ActivePowerTimeSeriesParameter__PowerLoad"),
        (PA.ExpressionName(IOM.ProductionCostExpression, PSY.ThermalStandard),
            IOM.ExpressionKey(IOM.ProductionCostExpression, PSY.ThermalStandard),
            "ProductionCostExpression__ThermalStandard"),
        (PA.DualName(POM.CopperPlateBalanceConstraint, PSY.System),
            IOM.ConstraintKey(POM.CopperPlateBalanceConstraint, PSY.System),
            "CopperPlateBalanceConstraint__System"),
        (
            PA.VariableName(
                POM.ActivePowerReserveVariable,
                PSY.OnlineReserve{PSY.ReserveUp},
            ),
            IOM.VariableKey(
                POM.ActivePowerReserveVariable,
                PSY.OnlineReserve{PSY.ReserveUp},
            ), "ActivePowerReserveVariable__OnlineReserve__ReserveUp"),
    ]
    for (key, iom_key, name) in cases
        @test PA.get_name(key) == name
        @test IOM.encode_key_as_string(iom_key) == name
        @test isempty(PA.get_qualifiers(key))
    end
end

@testset "a key built from a unit-parameterized component type drops the unit parameter" begin
    reserve = PSY.get_component(
        PSY.OnlineReserve{PSY.ReserveUp},
        multi_axis_system(or_sys),
        "Reg_Up",
    )
    T = typeof(reserve)
    @test isconcretetype(T)
    name = "ActivePowerReserveVariable__OnlineReserve__ReserveUp"
    @test PA.get_name(PA.VariableName(POM.ActivePowerReserveVariable, T)) == name
    @test IOM.encode_key_as_string(IOM.VariableKey(POM.ActivePowerReserveVariable, T)) ==
          name
end

@testset "a key built from types reads the dataset its name reads" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    @test PA.read_key_wide(
        out,
        PA.VariableName(IOM.ActivePowerVariable, PSY.ThermalStandard),
    ) ==
          PA.read_key_wide(out, or_key)
end

@testset "list_dataset_names lists each container's datasets, sorted" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys; with_bounds = true))
    @test list_dataset_names(out, PA.VariableName) ==
          ["ActivePowerVariable__ThermalStandard"]
    @test list_dataset_names(out, PA.AuxVariableName) == ["VoltageMagnitude__ACBus"]
    @test list_dataset_names(out, PA.ParameterName) ==
          ["ActivePowerTimeSeriesParameter__PowerLoad"]
    @test list_dataset_names(out, PA.ExpressionName) ==
          ["ProductionCostExpression__ThermalStandard"]
    @test list_dataset_names(out, PA.DualName) ==
          [
        "FlowRateConstraint__Line__lb",
        "FlowRateConstraint__Line__ub",
        "NodalBalanceConstraint__ACBus",
    ]
end

@testset "a dataset without a container annotation is in no list" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    model = PA.get_model(out)
    datasets = IS.get_datasets(model)
    i = findfirst(d -> IS.get_name(d) == "NodalBalanceConstraint__ACBus", datasets)
    annotated = datasets[i]
    datasets[i] = IS.dataset_descriptor(
        IS.get_name(annotated), IS.get_entry_type(annotated),
        IS.get_dataset_axes(model, annotated);
        quantity_kind = IS.get_quantity_kind(annotated),
        unit_system = IS.get_unit_system(annotated),
    )
    for K in (
        PA.VariableName,
        PA.AuxVariableName,
        PA.ParameterName,
        PA.ExpressionName,
        PA.DualName,
    )
        @test !("NodalBalanceConstraint__ACBus" in list_dataset_names(out, K))
    end
end

@testset "execution_timestamps gives the execution starts or the emulator's time rows" begin
    start = FIXTURE_START
    @test execution_timestamps(
        load_outputs(write_synthetic_outputs(mktempdir(), or_sys)),
    ) ==
          [start, start + Dates.Hour(2)]
    @test execution_timestamps(
        load_outputs(write_synthetic_outputs(mktempdir(), or_sys; executions = 3)),
    ) ==
          [start, start + Dates.Hour(2), start + Dates.Hour(4)]
    @test execution_timestamps(
        load_outputs(
            write_synthetic_outputs(mktempdir(), or_sys; model_type = "emulation"),
        ),
    ) ==
          [start + Dates.Hour(i) for i in 0:3]
end
