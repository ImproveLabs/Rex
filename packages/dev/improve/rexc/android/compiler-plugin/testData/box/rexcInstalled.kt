// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import dev.improve.rexc.RS
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule
import dev.improve.rexc.RexcNotInstalledException
import dev.improve.rexc.RexcPin
import dev.improve.rexc.RexcSpec
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.boxsupport.argumentDescriptors
import io.github.expo.modules.v2.types.TypeDescriptor

fun interface InstalledIntCallback {
  operator fun invoke(arg0: Int): Int
}

fun interface InstalledFlagCallback {
  operator fun invoke(arg0: Long): Boolean
}

class InstalledSpecProfiles(
  val create: InstalledIntCallback,
  val check: InstalledFlagCallback,
)

@RexcSpec(name = "Installed")
abstract class InstalledSpec : Module() {
  @Volatile private var _installedProfiles: InstalledSpecProfiles? = null
  val profiles: InstalledSpecProfiles
    get() = _installedProfiles ?: throw RexcNotInstalledException("Installed", "profiles")
  val profilesOrNull: InstalledSpecProfiles?
    get() = _installedProfiles

  @RS @RexcPin(fingerprint = "0000000000000001", shape = "(ff)V")
  fun installProfiles(create: InstalledIntCallback, check: InstalledFlagCallback) {
    _installedProfiles = InstalledSpecProfiles(create, check)
  }

  @Volatile private var _installedDecider: InstalledIntCallback? = null
  val decider: InstalledIntCallback
    get() = _installedDecider ?: throw RexcNotInstalledException("Installed", "decider")
  val deciderOrNull: InstalledIntCallback?
    get() = _installedDecider

  @RS @RexcPin(fingerprint = "0000000000000002", shape = "(f)V")
  fun installDecider(run: InstalledIntCallback) {
    _installedDecider = run
  }

  @Rexc @RexcPin(fingerprint = "0000000000000003", shape = "(I)I")
  abstract fun decide(value: Int): Int
}

@RexcModule
class InstalledModule : InstalledSpec() {
  override fun decide(value: Int): Int = decider(value)
}

fun box(): String {
  val module = InstalledModule()
  if (module.profilesOrNull != null) return "FAIL: profilesOrNull was not null"
  if (module.deciderOrNull != null) return "FAIL: deciderOrNull was not null"
  val error = try {
    module.profiles
    return "FAIL: expected RexcNotInstalledException"
  } catch (e: RexcNotInstalledException) {
    e
  }
  if (error.code != "ERR_REXC_NOT_INSTALLED") return "FAIL: code ${error.code}"
  if (error.module != "Installed" || error.member != "profiles") return "FAIL: ${error.module}.${error.member}"

  module.installProfiles(InstalledIntCallback { it + 1 }, InstalledFlagCallback { it > 0L })
  module.installDecider(InstalledIntCallback { it * 2 })
  if (module.profiles.create(4) != 5 || !module.profiles.check(1L)) return "FAIL: profiles"
  if (module.decide(21) != 42) return "FAIL: decide"

  val table = module.`rexc$ExpoModulesV2`().orEmpty()
  if ("function\tinstallProfiles\t(ff)V\t(Ljava/lang/Object;Ljava/lang/Object;)V\t0000000000000001" !in table) {
    return "FAIL: missing installProfiles in $table"
  }
  if ("function\tinstallDecider\t(f)V\t(Ljava/lang/Object;)V\t0000000000000002" !in table) {
    return "FAIL: missing installDecider in $table"
  }

  val profileArgs = argumentDescriptors(module, "installProfiles")
  val createDesc = profileArgs[0] as? TypeDescriptor.Function ?: return "FAIL: create is ${profileArgs[0]}"
  val checkDesc = profileArgs[1] as? TypeDescriptor.Function ?: return "FAIL: check is ${profileArgs[1]}"
  if (createDesc.primitive?.shape != "I>I") return "FAIL: create shape ${createDesc.primitive?.shape}"
  if (checkDesc.primitive?.shape != "J>Z") return "FAIL: check shape ${checkDesc.primitive?.shape}"

  val deciderArgs = argumentDescriptors(module, "installDecider")
  val runDesc = deciderArgs[0] as? TypeDescriptor.Function ?: return "FAIL: run is ${deciderArgs[0]}"
  if (runDesc.primitive?.shape != "I>I") return "FAIL: run shape ${runDesc.primitive?.shape}"

  return "OK"
}
