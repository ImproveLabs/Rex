use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

use rexc_decl::{
    codes,
    rust_module::{extend_rust_fingerprint, rust_listener_fingerprint, rust_module_fingerprint},
    Diagnostic, ListenerDecl, RustFunction, RustModuleDecl, RustType,
};
use syn::{spanned::Spanned, GenericArgument, PathArguments, Type, TypeParamBound};

use super::{types, Project};

#[derive(Default)]
pub(crate) struct Lifetimes<'a> {
    pub(crate) objects: BTreeMap<&'a str, &'a RustModuleDecl>,
    pub(crate) listeners: BTreeMap<&'a str, &'a ListenerDecl>,
    pub(crate) dependencies: BTreeMap<&'a str, (u64, BTreeSet<&'a str>)>,
    pub(crate) records: BTreeSet<String>,
    /// The objects and listeners the crate's own modules reach: those `rexc.json` lists, and the host registers
    /// under this crate. `objects` and `listeners` also hold the ones the crate declares, for its TypeScript.
    pub(crate) reached: BTreeSet<&'a str>,
}

pub(super) fn read<'a>(project: &'a Project, projects: &BTreeMap<&Path, &Project>) -> Result<Lifetimes<'a>, String> {
    let mut out = Lifetimes::default();
    for owner in projects.values().copied() {
        let mut names: BTreeSet<_> = owner.declarations.types.iter().map(RustType::name).collect();
        for (name, span) in owner
            .declarations
            .rust_objects
            .iter()
            .map(|value| (&value.name, value.span))
            .chain(owner.declarations.rust_listeners.iter().map(|value| (&value.name, value.span)))
        {
            if !names.insert(name.as_str()) {
                return Err(Diagnostic::new(codes::DUPLICATE_TYPE, span, "more than one Rexc type has this name")
                    .within(name)
                    .help("give each Rexc type in this crate a distinct name")
                    .in_file(owner.files.get(name).map(String::as_str).unwrap_or(&owner.source_dir)));
            }
        }
        for module in owner.declarations.rust_modules.iter().chain(&owner.declarations.rust_objects) {
            validate_functions(owner, &module.name, &module.functions, false)?;
        }
        for listener in &owner.declarations.rust_listeners {
            validate_functions(owner, &listener.name, &listener.functions, true)?;
        }
        for (name, fields) in owner.declarations.record_fields.iter().chain(&owner.declarations.union_fields) {
            for field in fields {
                let site = field.ident.as_ref().map_or_else(|| name.clone(), |id| format!("{name}.{id}"));
                let file = owner
                    .declarations
                    .types
                    .iter()
                    .position(|ty| ty.name() == name)
                    .and_then(|index| owner.type_files.get(index))
                    .map(String::as_str)
                    .unwrap_or(&owner.source_dir);
                let check = Placement { owner, file, site: &site, parameter: false, queued: false };
                check.visit(&field.ty, true, false, Handle::Plain)?;
            }
        }
    }
    for module in &project.declarations.rust_modules {
        let (objects, listeners) = reach(project, &module.name, &module.functions, &mut out.records)?;
        let hashes: Vec<_> = objects
            .iter()
            .map(|(&name, value)| (name, rust_module_fingerprint(value)))
            .chain(listeners.iter().map(|(&name, value)| (name, rust_listener_fingerprint(value))))
            .collect();
        out.dependencies.insert(
            &module.name,
            (extend_rust_fingerprint(rust_module_fingerprint(module), &hashes), objects.keys().copied().collect()),
        );
        out.objects.extend(objects);
        out.listeners.extend(listeners);
    }
    out.reached = out.objects.keys().chain(out.listeners.keys()).copied().collect();
    // The crate writes the web wrapper of each object it declares, and its TypeScript declares each one it declares,
    // with what they reach, even when only another crate's module hands them out.
    for object in &project.declarations.rust_objects {
        let (objects, listeners) = reach(project, &object.name, &object.functions, &mut out.records)?;
        out.objects.insert(&object.name, object);
        out.objects.extend(objects);
        out.listeners.extend(listeners);
    }
    for listener in &project.declarations.rust_listeners {
        let (objects, listeners) = reach(project, &listener.name, &listener.functions, &mut out.records)?;
        out.listeners.insert(&listener.name, listener);
        out.objects.extend(objects);
        out.listeners.extend(listeners);
    }
    Ok(out)
}

type Handles<'a> = (BTreeMap<&'a str, &'a RustModuleDecl>, BTreeMap<&'a str, &'a ListenerDecl>);

fn reach<'a>(
    project: &'a Project,
    module: &str,
    functions: &[RustFunction],
    records: &mut BTreeSet<String>,
) -> Result<Handles<'a>, String> {
    let mut pending = Vec::new();
    let mut visited = BTreeSet::new();
    let mut objects = BTreeMap::new();
    let mut listeners = BTreeMap::new();
    enqueue_functions(project, module, functions, &mut pending)?;
    while let Some((scope, imports, name)) = pending.pop() {
        let owner = types::declaring_project(scope, module, &name, imports)?;
        if !visited.insert((owner.root.as_path(), name.clone())) {
            continue;
        }
        let mut children = Vec::new();
        let imports = if let Some(object) = types::object(owner, &name) {
            objects.insert(object.name.as_str(), object);
            enqueue_functions(owner, &name, &object.functions, &mut pending)?;
            continue;
        } else if let Some(listener) = types::listener(owner, &name) {
            listeners.insert(listener.name.as_str(), listener);
            enqueue_functions(owner, &name, &listener.functions, &mut pending)?;
            continue;
        } else {
            records.insert(name.clone());
            match owner.declarations.find(&name) {
                Some(RustType::Record { fields, .. }) => fields.iter().for_each(|(_, ty)| ty.names(&mut children)),
                Some(RustType::Union { cases, .. }) => {
                    cases.iter().flat_map(|case| &case.values).for_each(|(_, ty)| ty.names(&mut children))
                }
                _ => {}
            }
            owner.declarations.type_imports.get(&name)
        };
        pending.extend(children.into_iter().map(|child| (owner, imports, child)));
    }
    Ok((objects, listeners))
}

fn enqueue_functions<'a>(
    project: &'a Project,
    module: &str,
    functions: &[RustFunction],
    pending: &mut Vec<(&'a Project, Option<&'a rexc_decl::TypeImports>, String)>,
) -> Result<(), String> {
    let imports = project.declarations.rust_module_imports.get(module);
    pending.extend(functions.iter().flat_map(types::function_names).map(|name| (project, imports, name)));
    for function in functions {
        let Some(ty) = &function.error else { continue };
        let site = format!("{module}::{}", function.name);
        let (owner, error) = super::rust_exports::error_codes(project, module, ty, &site, imports)?;
        let imports = owner.declarations.type_imports.get(&error.name);
        let mut names = Vec::new();
        super::rust_exports::error_names(error, &mut names);
        pending.extend(names.into_iter().map(|name| (owner, imports, name)));
    }
    Ok(())
}

fn validate_functions(owner: &Project, name: &str, functions: &[RustFunction], queued: bool) -> Result<(), String> {
    let file = owner.files.get(name).map(String::as_str).unwrap_or(&owner.source_dir);
    for function in functions {
        let site = format!("{name}::{}", function.name);
        let check = Placement { owner, file, site: &site, parameter: true, queued };
        for parameter in &function.parameters {
            check.visit(&parameter.rust_ty, false, false, Handle::Plain)?;
        }
        if let Some(ty) = &function.return_ty {
            Placement { parameter: false, ..check }.visit(ty, false, false, Handle::Plain)?;
        }
    }
    Ok(())
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Handle {
    Plain,
    Borrowed,
    Arc,
    Box,
}

struct Placement<'a> {
    owner: &'a Project,
    file: &'a str,
    site: &'a str,
    parameter: bool,
    queued: bool,
}

impl Placement<'_> {
    fn visit(&self, ty: &Type, nested: bool, map: bool, handle: Handle) -> Result<(), String> {
        let error = |message, help| {
            Diagnostic::new(codes::LIFETIME_POSITION, ty.span(), message)
                .within(self.site)
                .help(help)
                .in_file(self.file)
        };
        match ty {
            Type::Reference(r) => self.visit(&r.elem, nested, map, Handle::Borrowed)?,
            Type::Slice(s) => self.visit(&s.elem, true, map, Handle::Plain)?,
            Type::TraitObject(object) => {
                let declared = object.bounds.iter().any(|bound| match bound {
                    TypeParamBound::Trait(bound) => bound.path.segments.last().is_some_and(|part| {
                        let name = part.ident.to_string();
                        std::iter::once(self.owner)
                            .chain(self.owner.dependencies.iter().map(|dependency| &**dependency))
                            .any(|p| types::listener(p, &name).is_some())
                    }),
                    _ => false,
                });
                if !declared || !self.parameter || nested || self.queued || !matches!(handle, Handle::Arc | Handle::Box)
                {
                    return Err(error(
                        "a listener is a direct Rust export parameter",
                        "take Box<dyn Listener> or Arc<dyn Listener> separately",
                    ));
                }
            }
            Type::Path(path) => {
                let Some(last) = path.path.segments.last() else { return Ok(()) };
                let name = last.ident.to_string();
                if let PathArguments::AngleBracketed(args) = &last.arguments {
                    let wrapper = match name.as_str() {
                        "Arc" => Some(Handle::Arc),
                        "Box" => Some(Handle::Box),
                        _ => None,
                    };
                    if wrapper.is_some() && handle != Handle::Plain {
                        return Err(error(
                            "an object or listener cannot combine handle wrappers",
                            "use Arc<Object> or one boxed or shared listener",
                        ));
                    }
                    for arg in &args.args {
                        if let GenericArgument::Type(child) = arg {
                            self.visit(
                                child,
                                nested || wrapper.is_none(),
                                map || name == "HashMap",
                                wrapper.unwrap_or(Handle::Plain),
                            )?;
                        }
                    }
                } else if std::iter::once(self.owner)
                    .chain(self.owner.dependencies.iter().map(|dependency| &**dependency))
                    .any(|p| types::object(p, &name).is_some())
                {
                    let acceptable = !map
                        && (handle == Handle::Arc
                            || !nested
                                && if self.parameter {
                                    !self.queued && handle == Handle::Borrowed
                                } else {
                                    handle == Handle::Plain
                                });
                    if !acceptable {
                        return Err(error("invalid object ownership or container", "use &Object or Arc<Object> as a parameter, Object or Arc<Object> as a result, and Arc<Object> in lists, optionals, records and unions; use a list of records instead of a map"));
                    }
                } else if std::iter::once(self.owner)
                    .chain(self.owner.dependencies.iter().map(|dependency| &**dependency))
                    .any(|p| types::listener(p, &name).is_some())
                    || matches!(handle, Handle::Arc | Handle::Box)
                {
                    return Err(error(
                        "this handle does not name an object or listener",
                        "declare the object or pass a separate Box<dyn Listener> or Arc<dyn Listener> parameter",
                    ));
                }
            }
            _ => {}
        }
        Ok(())
    }
}
