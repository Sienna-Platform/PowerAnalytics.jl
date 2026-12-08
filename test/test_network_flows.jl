test_nf_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")

const _NF_NODAL = Dict{String, Any}("network_resolution" => "nodal")

@testset "load_network_factors refuses an aggregate model" begin
    dir = write_synthetic_outputs(
        mktempdir(), test_nf_sys;
        settings = Dict{String, Any}("network_resolution" => "aggregate"),
    )
    out = load_outputs(dir)
    @test_throws ArgumentError load_network_factors(out)
    msg = _error_message(() -> load_network_factors(out))
    @test occursin("network_resolution", msg)
    @test occursin("aggregate", msg)
end

@testset "load_network_factors refuses a model without network_resolution" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_nf_sys))
    @test_throws ArgumentError load_network_factors(out)
    @test occursin("network_resolution", _error_message(() -> load_network_factors(out)))
end

@testset "load_network_factors refuses a nodal model without the attachment" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_nf_sys; settings = _NF_NODAL),
    )
    @test_throws ArgumentError load_network_factors(out)
    msg = _error_message(() -> load_network_factors(out))
    @test occursin("network_factors", msg)
    @test occursin("model", msg)
end

@testset "load_network_factors refuses variable phase shifters" begin
    out = load_outputs(
        write_synthetic_outputs(
            mktempdir(), test_nf_sys;
            settings = _NF_NODAL, with_phase_shifter_angle = true,
        ),
    )
    @test_throws ArgumentError load_network_factors(out)
    @test occursin("PhaseShifterAngle", _error_message(() -> load_network_factors(out)))
end

@testset "attachment format and version checks" begin
    good = IS.OutputsAttachment(;
        name = "network_factors", format = "power_network_factors", format_version = 1)
    @test PA._check_attachment_format(good, "m") === nothing
    bad_format = IS.OutputsAttachment(;
        name = "network_factors", format = "other", format_version = 1)
    @test_throws ArgumentError PA._check_attachment_format(bad_format, "m")
    @test occursin(
        "other",
        _error_message(() -> PA._check_attachment_format(bad_format, "m")),
    )
    bad_version = IS.OutputsAttachment(;
        name = "network_factors", format = "power_network_factors", format_version = 2)
    @test_throws ArgumentError PA._check_attachment_format(bad_version, "m")
end

@testset "factor system UUID check" begin
    a = Base.UUID(1)
    b = Base.UUID(2)
    @test PA._check_system_uuid(a, a, "m") === nothing
    @test_throws ArgumentError PA._check_system_uuid(b, a, "m")
    msg = _error_message(() -> PA._check_system_uuid(b, a, "m"))
    @test occursin(string(a), msg) && occursin(string(b), msg)
    @test_throws ArgumentError PA._check_system_uuid(nothing, a, "m")
end

@testset "bus labels are bus names of the attached system" begin
    bus = PSY.get_component(PSY.ACBus, test_nf_sys, "nodeA")
    @test PA._bus_number(test_nf_sys, "nodeA", "ActivePowerBalance__ACBus") ==
          PSY.get_number(bus)
    @test_throws ArgumentError PA._bus_number(
        test_nf_sys, "no_such_bus", "ActivePowerBalance__ACBus")
    msg = _error_message(
        () -> PA._bus_number(test_nf_sys, "no_such_bus", "ActivePowerBalance__ACBus"),
    )
    @test occursin("no_such_bus", msg) && occursin("ActivePowerBalance__ACBus", msg)
end

@testset "load_outputs from the bundle keeps the source system UUID" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_nf_sys))
    @test PSY.get_system_uuid(IS.get_source_data(out)) ==
          Base.UUID(IS.get_source_data_uuid(PA.get_model(out)))
end

@testset "load_outputs keeps the UUID of a user-passed system" begin
    dir = write_synthetic_outputs(mktempdir(), test_nf_sys)
    uuid = PSY.get_system_uuid(test_nf_sys)
    out = load_outputs(dir, test_nf_sys)
    @test PSY.get_system_uuid(IS.get_source_data(out)) == uuid
end
