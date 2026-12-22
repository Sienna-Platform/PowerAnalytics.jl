test_lo_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")

function _count_components(sys::PSY.System)
    return length(collect(PSY.get_components(PSY.Component, sys)))
end

@testset "load_outputs one-argument form loads the bundled system" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys)
    out = load_outputs(dir)
    loaded = IS.get_source_data(out)
    @test PSY.get_name(loaded) == PSY.get_name(test_lo_sys)
    @test _count_components(loaded) == _count_components(test_lo_sys)
    @test PA.get_model_name(out) == "model"
    @test IS.get_name(PA.get_model(out)) == "model"
    @test IS.get_models(IS.get_document(PA.get_reader(out))) == [PA.get_model(out)]
end

@testset "load_outputs one-argument form throws when a bundle component is renamed" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys)
    bundle = joinpath(dir, only(filter(startswith("system-"), readdir(dir))))
    rm(bundle; recursive = true)
    renamed_sys = deepcopy(test_lo_sys)
    PSY.set_name!(
        renamed_sys,
        first(PSY.get_components(PSY.ThermalStandard, renamed_sys)),
        "renamed_unit",
    )
    IS.write_system_bundle(renamed_sys, bundle)
    @test_throws ArgumentError load_outputs(dir)
end

@testset "load_outputs keeps the System UUID of the document" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys)
    @test PSY.get_system_uuid(IS.get_source_data(load_outputs(dir))) ==
          PSY.get_system_uuid(test_lo_sys)
end

@testset "load_outputs two-argument form validates the components" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys)
    out = load_outputs(dir, test_lo_sys)
    @test IS.get_source_data(out) === test_lo_sys
    short_sys = deepcopy(test_lo_sys)
    removed = first(PSY.get_components(PSY.ThermalStandard, short_sys))
    PSY.remove_component!(short_sys, removed)
    @test_throws ArgumentError load_outputs(dir, short_sys)
end

@testset "load_outputs throws for a FAILED artifact" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; status = :failed)
    @test_throws ArgumentError load_outputs(dir)
    msg = _error_message(() -> load_outputs(dir))
    @test occursin(dir, msg)
    @test occursin("FAILED", msg)
    @test occursin("ignore_status = true", msg)
    @test_logs (:warn, r"FAILED") match_mode = :any load_outputs(dir; ignore_status = true)
end

@testset "load_outputs refuses a RUNNING artifact unless ignore_status" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; status = :running)
    @test_throws ArgumentError load_outputs(dir)
    msg = _error_message(() -> load_outputs(dir))
    @test occursin(dir, msg) && occursin("RUNNING", msg) &&
          occursin("ignore_status = true", msg)
    @test_throws ArgumentError load_outputs(dir, test_lo_sys)
    @test PA.get_model_name(load_outputs(dir; ignore_status = true)) == "model"
    @test IS.get_source_data(load_outputs(dir, test_lo_sys; ignore_status = true)) ===
          test_lo_sys
end

@testset "load_outputs needs the model keyword for two models" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; models = ["alpha", "beta"])
    @test_throws ArgumentError load_outputs(dir)
    msg = _error_message(() -> load_outputs(dir))
    @test occursin("alpha", msg) && occursin("beta", msg)
    @test PA.get_model_name(load_outputs(dir; model = "beta")) == "beta"
    @test_throws ArgumentError load_outputs(dir; model = "gamma")
    @test occursin(dir, _error_message(() -> load_outputs(dir; model = "gamma")))
end

@testset "get_base_power reads the model settings" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; model_type = "emulation")
    @test PA.get_base_power(load_outputs(dir)) == FIXTURE_BASE_POWER
end

@testset "load_outputs rejects a model without base_power" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; with_base_power = false)
    @test_throws Exception load_outputs(dir, test_lo_sys)
end
