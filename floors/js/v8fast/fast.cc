// Node only: raw V8 callbacks and V8 Fast API calls, below Node-API. Not ABI-stable:
// built against Node 26's V8 14.6 headers plus the matching v8-fast-api-calls.h,
// which Node does not ship (fetched from v8/v8 at 14.6.202.34).
#include <node.h>
#include <cstring>
#include "v8-fast-api-calls.h"

using namespace v8;

namespace {
char ASCII16[] = "abcdefghijklmnop";
char ASCII1K[1024];
Eternal<String> keys[10];
Eternal<Object> proto;

void SlowNoop(const FunctionCallbackInfo<Value>&) {}
void FastNoop(Local<Value>) {}
void SlowAdd(const FunctionCallbackInfo<Value>& info) {
  Local<Context> context = info.GetIsolate()->GetCurrentContext();
  int32_t a = info[0]->Int32Value(context).FromJust(), b = info[1]->Int32Value(context).FromJust();
  info.GetReturnValue().Set(a + b);
}
int32_t FastAdd(Local<Value>, int32_t a, int32_t b) { return a + b; }
// String in: length + first byte, without copying (a flat string's view).
void SlowStrIn(const FunctionCallbackInfo<Value>& info) {
  String::ValueView view(info.GetIsolate(), info[0].As<String>());
  info.GetReturnValue().Set(view.length() + (view.is_one_byte() ? view.data8()[0] : view.data16()[0]));
}
int32_t FastStrIn(Local<Value>, Local<Value> s, FastApiCallbackOptions& options) {
  String::ValueView view(options.isolate, s.As<String>());
  return view.length() + (view.is_one_byte() ? view.data8()[0] : view.data16()[0]);
}
// String in, copied out as UTF-8 into a stack buffer (what a native body that wants bytes needs).
void SlowStrInUtf8(const FunctionCallbackInfo<Value>& info) {
  char buf[4096];
  Local<String> s = info[0].As<String>();
  size_t n = s->WriteUtf8V2(info.GetIsolate(), buf, sizeof buf);
  info.GetReturnValue().Set(static_cast<int32_t>(n) + buf[0]);
}
int32_t FastStrInUtf8(Local<Value>, Local<Value> s, FastApiCallbackOptions& options) {
  char buf[4096];
  size_t n = s.As<String>()->WriteUtf8V2(options.isolate, buf, sizeof buf);
  return static_cast<int32_t>(n) + buf[0];
}
void OutOneByte16(const FunctionCallbackInfo<Value>& info) {
  info.GetReturnValue().Set(
      String::NewFromOneByte(info.GetIsolate(), reinterpret_cast<uint8_t*>(ASCII16), NewStringType::kNormal, 16)
          .ToLocalChecked());
}
void OutOneByte1K(const FunctionCallbackInfo<Value>& info) {
  info.GetReturnValue().Set(
      String::NewFromOneByte(info.GetIsolate(), reinterpret_cast<uint8_t*>(ASCII1K), NewStringType::kNormal, 1024)
          .ToLocalChecked());
}
void OutUtf8_16(const FunctionCallbackInfo<Value>& info) {
  info.GetReturnValue().Set(String::NewFromUtf8(info.GetIsolate(), ASCII16, NewStringType::kNormal, 16).ToLocalChecked());
}
// Echo: copy out (a ValueView forbids allocation while it lives), then create.
void Echo(const FunctionCallbackInfo<Value>& info) {
  Isolate* isolate = info.GetIsolate();
  Local<String> s = info[0].As<String>();
  int n = s->Length();
  Local<String> out;
  if (s->IsOneByte()) {
    uint8_t buf[4096];
    s->WriteOneByteV2(isolate, 0, n, buf);
    out = String::NewFromOneByte(isolate, buf, NewStringType::kNormal, n).ToLocalChecked();
  } else {
    uint16_t buf[2048];
    s->WriteV2(isolate, 0, n, buf);
    out = String::NewFromTwoByte(isolate, buf, NewStringType::kNormal, n).ToLocalChecked();
  }
  info.GetReturnValue().Set(out);
}
const double V10[10] = {1, 2, 3.5, 4, 5, 6.25, 7, 1, 0, 1};
void Values10(Isolate* isolate, Local<Value>* v) {
  for (int i = 0; i < 7; i++) v[i] = Number::New(isolate, V10[i]);
  for (int i = 7; i < 10; i++) v[i] = Boolean::New(isolate, V10[i] != 0);
}
// Object::New with names and values in one call.
void Rec10New(const FunctionCallbackInfo<Value>& info) {
  Isolate* isolate = info.GetIsolate();
  Local<Name> names[10];
  Local<Value> values[10];
  for (int i = 0; i < 10; i++) names[i] = keys[i].Get(isolate);
  Values10(isolate, values);
  info.GetReturnValue().Set(Object::New(isolate, proto.Get(isolate), names, values, 10));
}
void Rec10Set(const FunctionCallbackInfo<Value>& info) {
  Isolate* isolate = info.GetIsolate();
  Local<Context> context = isolate->GetCurrentContext();
  Local<Value> values[10];
  Values10(isolate, values);
  Local<Object> o = Object::New(isolate);
  for (int i = 0; i < 10; i++) o->CreateDataProperty(context, keys[i].Get(isolate), values[i]).Check();
  info.GetReturnValue().Set(o);
}

void Method(Local<Object> exports, Local<Context> context, const char* name, FunctionCallback slow,
            const CFunction* fast) {
  Isolate* isolate = Isolate::GetCurrent();
  Local<FunctionTemplate> t =
      FunctionTemplate::New(isolate, slow, Local<Value>(), Local<Signature>(), 0, ConstructorBehavior::kThrow,
                            SideEffectType::kHasSideEffect, fast);
  exports->Set(context, String::NewFromUtf8(isolate, name).ToLocalChecked(), t->GetFunction(context).ToLocalChecked())
      .Check();
}

const CFunction fast_noop = CFunction::Make(FastNoop);
const CFunction fast_add = CFunction::Make(FastAdd);
const CFunction fast_str_in = CFunction::Make(FastStrIn);
const CFunction fast_str_in_utf8 = CFunction::Make(FastStrInUtf8);
}  // namespace

NODE_MODULE_INIT(/* exports, module, context */) {
  Isolate* isolate = Isolate::GetCurrent();
  for (int i = 0; i < 1024; i++) ASCII1K[i] = 'a' + i % 26;
  const char* names[10] = {"a", "b", "c", "d", "e", "f", "g", "h", "i", "j"};
  for (int i = 0; i < 10; i++)
    keys[i].Set(isolate, String::NewFromUtf8(isolate, names[i], NewStringType::kInternalized).ToLocalChecked());
  Local<Object> object = context->Global()->Get(context, String::NewFromUtf8Literal(isolate, "Object")).ToLocalChecked().As<Object>();
  proto.Set(isolate, object->Get(context, String::NewFromUtf8Literal(isolate, "prototype")).ToLocalChecked().As<Object>());
  Method(exports, context, "slowNoop", SlowNoop, nullptr);
  Method(exports, context, "slowAdd", SlowAdd, nullptr);
  Method(exports, context, "fastNoop", SlowNoop, &fast_noop);
  Method(exports, context, "fastAdd", SlowAdd, &fast_add);
  Method(exports, context, "slowStrIn", SlowStrIn, nullptr);
  Method(exports, context, "fastStrIn", SlowStrIn, &fast_str_in);
  Method(exports, context, "slowStrInUtf8", SlowStrInUtf8, nullptr);
  Method(exports, context, "fastStrInUtf8", SlowStrInUtf8, &fast_str_in_utf8);
  Method(exports, context, "outOneByte16", OutOneByte16, nullptr);
  Method(exports, context, "outOneByte1K", OutOneByte1K, nullptr);
  Method(exports, context, "outUtf8_16", OutUtf8_16, nullptr);
  Method(exports, context, "echo", Echo, nullptr);
  Method(exports, context, "rec10New", Rec10New, nullptr);
  Method(exports, context, "rec10Set", Rec10Set, nullptr);
}
