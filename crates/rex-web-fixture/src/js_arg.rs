//! `JsArg` for fixture declared types (wasm web boundary).

#![cfg(target_arch = "wasm32")]

use crate::{Axis, Point, Step};
use rex::web::js_wire::{self, JsArg};
use rex::Result;
use wasm_bindgen::JsValue;

impl JsArg for Point {
    fn from_js(value: &JsValue) -> Result<Self> {
        let object = js_wire::as_object(value)?;
        Ok(Point {
            x: JsArg::from_js(&js_wire::object_get(&object, "x")?)?,
            y: JsArg::from_js(&js_wire::object_get(&object, "y")?)?,
        })
    }

    fn into_js(self) -> JsValue {
        let object = js_sys::Object::new();
        let _ = js_sys::Reflect::set(&object, &JsValue::from_str("x"), &self.x.into_js());
        let _ = js_sys::Reflect::set(&object, &JsValue::from_str("y"), &self.y.into_js());
        object.into()
    }
}

impl JsArg for Axis {
    fn from_js(value: &JsValue) -> Result<Self> {
        match String::from_js(value)?.as_str() {
            "horizontal" => Ok(Axis::Horizontal),
            "vertical" => Ok(Axis::Vertical),
            other => Err(rex::Error::new(
                "ERR_REX_ARGUMENT",
                format!("unknown Axis {other:?}"),
            )),
        }
    }

    fn into_js(self) -> JsValue {
        match self {
            Axis::Horizontal => JsValue::from_str("horizontal"),
            Axis::Vertical => JsValue::from_str("vertical"),
        }
    }
}

impl JsArg for Step {
    fn from_js(value: &JsValue) -> Result<Self> {
        let object = js_wire::as_object(value)?;
        let kind: String = JsArg::from_js(&js_wire::object_get(&object, "type")?)?;
        match kind.as_str() {
            "idle" => Ok(Step::Idle),
            "by" => Ok(Step::By {
                delta: JsArg::from_js(&js_wire::object_get(&object, "delta")?)?,
            }),
            other => Err(rex::Error::new(
                "ERR_REX_ARGUMENT",
                format!("unknown Step {other:?}"),
            )),
        }
    }

    fn into_js(self) -> JsValue {
        let object = js_sys::Object::new();
        match self {
            Step::Idle => {
                let _ = js_sys::Reflect::set(&object, &JsValue::from_str("type"), &JsValue::from_str("idle"));
            }
            Step::By { delta } => {
                let _ = js_sys::Reflect::set(&object, &JsValue::from_str("type"), &JsValue::from_str("by"));
                let _ = js_sys::Reflect::set(&object, &JsValue::from_str("delta"), &delta.into_js());
            }
        }
        object.into()
    }
}

