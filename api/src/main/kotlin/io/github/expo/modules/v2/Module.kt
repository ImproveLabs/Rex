package io.github.expo.modules.v2

abstract class Module : ExpoObject() {
  open fun onDestroy() = Unit
}
