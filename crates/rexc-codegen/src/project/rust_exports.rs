use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

use rexc_decl::{codes, quote_type, Diagnostic, ErrorCodesDecl, RustType, TypeImports};
use syn::spanned::Spanned;

use crate::{coded, spec::Crate, typescript};

use super::{types, Project};

/// JavaScript types and declared errors needed by a crate's Rust exports.
#[derive(Default)]
pub(crate) struct RustExports<'a> {
    pub(crate) lifetimes: super::lifetimes::Lifetimes<'a>,
    pub(crate) reachable: BTreeSet<String>,
    pub(crate) inputs: BTreeSet<String>,
    errors: BTreeMap<(&'a str, &'a str), &'a ErrorCodesDecl>,
}

impl<'a> RustExports<'a> {
    pub(crate) fn fingerprint(&self, name: &str) -> u64 {
        self.lifetimes.dependencies[name].0
    }
    pub(crate) fn errors(&self, module: &str, function: &str) -> Option<&'a ErrorCodesDecl> {
        self.errors.get(&(module, function)).copied()
    }
}

pub(super) fn read_rust_exports<'a>(
    project: &'a Project,
    projects: &BTreeMap<&Path, &'a Project>,
    krate: &Crate<'_>,
) -> Result<RustExports<'a>, String> {
    if projects.values().any(|p| !p.declarations.rust_modules.is_empty()) {
        check_union_uses(projects)?;
    }
    let mut exports = RustExports { lifetimes: super::lifetimes::read(project, projects)?, ..RustExports::default() };
    let mut registry_names: BTreeSet<_> = project.declarations.modules.iter().map(|m| m.js_name.as_str()).collect();
    let mut file_names: BTreeSet<_> = project.declarations.modules.iter().map(|m| m.name.as_str()).collect();
    let mut parameters = Vec::new();
    let mut results = Vec::new();
    for module in &project.declarations.rust_modules {
        if !registry_names.insert(&module.js_name) || !file_names.insert(&module.name) {
            return Err(coded(
                codes::DUPLICATE_MEMBER,
                &module.name,
                format!(
                    "more than one module uses the filename `{}` or registry name `{}`",
                    module.name, module.js_name
                ),
                "give each declaration a distinct Rust type name and registry name",
            ));
        }
        for function in &module.functions {
            if matches!(function.js_name.as_str(), "__rexcFingerprint" | "__rexcExpect") {
                return Err(coded(
                    codes::RESERVED_NAME,
                    &format!("{}::{}", module.name, function.name),
                    "the runtime reserves this name on a Rust module",
                    "rename the function",
                ));
            }
            for parameter in &function.parameters {
                types::names(&parameter.ty, &mut parameters);
            }
            types::names(&function.returns, &mut results);
            if let Some(error) = &function.error {
                let site = format!("{}::{}", module.name, function.name);
                let (_, declaration) = error_codes(
                    project,
                    &module.name,
                    error,
                    &site,
                    project.declarations.rust_module_imports.get(&module.name),
                )?;
                error_names(declaration, &mut results);
                exports.errors.insert((&module.name, &function.name), declaration);
            }
        }
    }
    for owner in projects.values() {
        for object in &owner.declarations.rust_objects {
            if !exports.lifetimes.objects.get(object.name.as_str()).is_some_and(|used| std::ptr::eq(*used, object)) {
                continue;
            }
            for function in &object.functions {
                if let Some(error) = &function.error {
                    let site = format!("{}::{}", object.name, function.name);
                    let (_, declaration) = error_codes(
                        owner,
                        &object.name,
                        error,
                        &site,
                        owner.declarations.rust_module_imports.get(&object.name),
                    )?;
                    error_names(declaration, &mut results);
                    exports.errors.insert((&object.name, &function.name), declaration);
                }
            }
        }
    }
    exports.inputs = typescript::reachable_types(krate, parameters);
    exports.inputs.extend(exports.lifetimes.records.iter().cloned());
    results.extend(exports.inputs.iter().cloned());
    exports.reachable = typescript::reachable_types(krate, results);
    Ok(exports)
}

pub(super) fn error_names(decl: &ErrorCodesDecl, out: &mut Vec<String>) {
    decl.variants.iter().flat_map(|variant| &variant.fields).for_each(|(_, shape)| shape.names(out));
}

pub(super) fn error_codes<'a>(
    project: &'a Project,
    module: &str,
    ty: &syn::TypePath,
    site: &str,
    imports: Option<&TypeImports>,
) -> Result<(&'a Project, &'a ErrorCodesDecl), String> {
    let name = ty.path.segments.last().unwrap().ident.to_string();
    let imported = imports.and_then(|i| i.get(&name));
    let qualified = (ty.path.segments.len() > 1).then(|| ty.path.segments[0].ident.to_string());
    let dependency = qualified.as_ref().or(imported).and_then(|alias| project.dependency_imports.get(alias));
    let declares = |owner: &&Project| {
        owner.declarations.error_codes.iter().any(|decl| decl.name == name)
            || owner.declarations.conditional_types.contains_key(&name)
    };
    let mut owners: Vec<_> = std::iter::once(project)
        .chain(project.dependencies.iter().map(|dependency| &**dependency))
        .filter(|owner| dependency.is_none_or(|path| path.as_ref() == Some(&owner.root)))
        .filter(declares)
        .collect();
    if dependency.is_none() && owners.first().is_some_and(|owner| owner.root == project.root) {
        owners.truncate(1);
    }
    let file = project.files.get(module).map_or(project.lib_file.as_str(), String::as_str);
    match owners.as_slice() {
        [owner] => {
            if let Some(decl) = owner.declarations.error_codes.iter().find(|decl| decl.name == name) {
                return Ok((owner, decl));
            }
            let gate = &owner.declarations.conditional_types[&name];
            Err(gate.diagnostic.in_file(gate.file.as_deref().unwrap_or(file)))
        }
        [first, second, ..] => Err(Diagnostic::new(
            codes::DUPLICATE_TYPE,
            ty.span(),
            format!("both `{}::{name}` and `{}::{name}` declare this error enum", first.name, second.name),
        )
        .within(site)
        .help("import the error enum from the crate that declares it")
        .in_file(file)),
        [] => Err(Diagnostic::new(
            codes::ERROR_CODES,
            ty.span(),
            format!("`{}` has no Rexc error declaration", quote_type(&syn::Type::Path(ty.clone()))),
        )
        .within(site)
        .help("derive `rexc::ErrorCodes` on the named error enum and give each variant a `#[rexc(code = \"…\")]`")
        .in_file(file)),
    }
}

#[derive(Default)]
struct UnionUses<'a> {
    rust: Option<String>,
    platform: Option<String>,
    owner: Option<&'a Project>,
}

/// Track references by declaring crate, including union uses in path dependencies.
fn check_union_uses<'a>(projects: &BTreeMap<&'a Path, &'a Project>) -> Result<(), String> {
    let mut unions = BTreeMap::new();
    for project in projects.values().copied() {
        for module in &project.declarations.rust_modules {
            for function in &module.functions {
                let roots = function.parameters.iter().map(|p| &p.ty).chain([&function.returns]);
                let site = format!("{}::{}::{}", project.name, module.name, function.name);
                record_uses(
                    project,
                    project.declarations.rust_module_imports.get(&module.name),
                    &site,
                    roots,
                    true,
                    &mut unions,
                )?;
            }
        }
        for module in project.declarations.modules.iter().filter(|m| m.audience != rexc_decl::Audience::Rs) {
            for member in module.members.iter().filter(|m| {
                m.exported_to_javascript(module)
                    && (module.kotlin.is_some() && m.on_android() || module.swift.is_some() && m.on_apple())
            }) {
                let roots = member.parameters.iter().map(|p| &p.ty).chain([&member.returns]);
                let site = format!("{}::{}::{}", project.name, module.name, member.name);
                record_uses(
                    project,
                    project.declarations.module_imports.get(&module.name),
                    &site,
                    roots,
                    false,
                    &mut unions,
                )?;
            }
        }
    }
    for ((_, name), uses) in unions {
        let (Some(rust), Some(platform), Some(owner)) = (uses.rust, uses.platform, uses.owner) else { continue };
        return Err(coded(
            codes::UNION_JS_SHAPES,
            &format!("{}::{name}", owner.name),
            format!("`{rust}` uses the tagged JavaScript shape and `{platform}` uses the platform JavaScript shape"),
            "declare separate unions for the two shapes or mark the platform member `#[rexc(rs)]`",
        ));
    }
    Ok(())
}

fn record_uses<'a, 't>(
    project: &'a Project,
    imports: Option<&'a TypeImports>,
    site: &str,
    roots: impl Iterator<Item = &'t rexc_decl::TypeRef>,
    rust: bool,
    unions: &mut BTreeMap<(&'a Path, String), UnionUses<'a>>,
) -> Result<(), String> {
    let mut names = Vec::new();
    roots.for_each(|ty| types::names(ty, &mut names));
    let mut pending: Vec<_> = names.into_iter().map(|name| (project, imports, name)).collect();
    let mut visited = BTreeSet::new();
    while let Some((scope, imports, name)) = pending.pop() {
        let owner = types::declaring_project(scope, site, &name, imports)?;
        if !visited.insert((owner.root.as_path(), name.clone())) {
            continue;
        }
        if let Some(functions) = types::object(owner, &name)
            .map(|value| &value.functions)
            .or_else(|| types::listener(owner, &name).map(|value| &value.functions))
        {
            if !rust {
                return Err(coded(
                    codes::LIFETIME_POSITION,
                    site,
                    "a platform module cannot use a Rust object or listener",
                    "take the handle through a Rust-implemented module",
                ));
            }
            let imports = owner.declarations.rust_module_imports.get(&name);
            pending.extend(functions.iter().flat_map(types::function_names).map(|name| (owner, imports, name)));
            continue;
        }
        let Some(ty) = owner.declarations.find(&name) else {
            let gate = &owner.declarations.conditional_types[&name];
            return Err(gate.diagnostic.in_file(gate.file.as_deref().unwrap_or(&owner.source_dir)));
        };
        let mut nested = Vec::new();
        match ty {
            RustType::Union { cases, .. } => {
                let uses = unions.entry((owner.root.as_path(), name.clone())).or_default();
                uses.owner = Some(owner);
                let target = if rust { &mut uses.rust } else { &mut uses.platform };
                target.get_or_insert_with(|| site.to_string());
                for (_, shape) in cases.iter().flat_map(|case| &case.values) {
                    shape.names(&mut nested);
                }
            }
            RustType::Record { fields, .. } => fields.iter().for_each(|(_, shape)| shape.names(&mut nested)),
            RustType::Enum { .. } => {}
        }
        let imports = owner.declarations.type_imports.get(&name);
        pending.extend(nested.into_iter().map(|name| (owner, imports, name)));
    }
    Ok(())
}
