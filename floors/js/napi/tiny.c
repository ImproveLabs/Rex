// The smallest Node-API add-on: one function. Measures dlopen + napi_register_module_v1 + first call.
#include <node_api.h>
static napi_value add(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2], r;
  int32_t a, b;
  napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
  napi_get_value_int32(env, argv[0], &a);
  napi_get_value_int32(env, argv[1], &b);
  napi_create_int32(env, a + b, &r);
  return r;
}
NAPI_MODULE_INIT() {
  napi_value fn;
  napi_create_function(env, "add", 3, add, NULL, &fn);
  napi_set_named_property(env, exports, "add", fn);
  return exports;
}
