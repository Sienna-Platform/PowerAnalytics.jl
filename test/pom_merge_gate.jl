# The merge-gate model of the PowerOperationsModels tests, included from its test utilities so
# that PowerAnalytics reads the same outputs file. The module brings in the names those
# utilities use, as the PowerOperationsModels test preamble does.
module POMMergeGate

using Dates
using Logging
using PowerSystems
using InfrastructureOptimizationModels
using PowerOperationsModels
import PowerSystemCaseBuilder as PSB
import PowerSystemCaseBuilder: PSITestSystems
import PowerNetworkMatrices as PNM
import HiGHS
import JuMP

const PSY = PowerSystems
const IOM = InfrastructureOptimizationModels

const HiGHS_optimizer = JuMP.optimizer_with_attributes(
    HiGHS.Optimizer,
    "time_limit" => 100.0,
    "random_seed" => 12345,
    "log_to_console" => false,
)

const POM_TEST_UTILS = joinpath(pkgdir(PowerOperationsModels), "test", "test_utils")
include(joinpath(POM_TEST_UTILS, "network_reduction_systems.jl"))
include(joinpath(POM_TEST_UTILS, "merge_gate_model.jl"))

end
