//! Snippets as Dart sees them, and the templates they are made of.

use std::collections::HashMap;

use flutter_rust_bridge::frb;
use vaelik_app::library::{self, SnippetEdit};
use vaelik_app::snippets::{BUILTINS, asked, render, variables};
use vaelik_app::vault::proto::Snippet;

use super::app::Vaelik;
use super::vault::VaultError;

/// A value for a variable: a default, or what the user typed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SnippetValue {
    pub name: String,
    pub value: String,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SnippetSpec {
    pub label: String,
    /// One or more lines, sent as if typed.
    pub script: String,
    #[frb(default = "const []")]
    pub defaults: Vec<SnippetValue>,
    /// Leave it typed, without pressing Enter.
    #[frb(default = "false")]
    pub type_only: bool,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SnippetView {
    pub id: String,
    pub rev: u64,
    pub spec: SnippetSpec,
    pub variables: SnippetVariables,
    #[frb(default = "false")]
    pub requires_review: bool,
}

/// What a script asks for, and which session values it uses.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SnippetVariables {
    pub asked: Vec<String>,
    pub builtins: Vec<String>,
}

fn variables_of(script: &str) -> SnippetVariables {
    SnippetVariables {
        asked: asked(script),
        builtins: variables(script)
            .into_iter()
            .filter(|v| BUILTINS.contains(&v.as_str()))
            .collect(),
    }
}

impl SnippetSpec {
    fn of(edit: SnippetEdit) -> Self {
        Self {
            label: edit.label,
            script: edit.script,
            defaults: edit
                .defaults
                .into_iter()
                .map(|(name, value)| SnippetValue { name, value })
                .collect(),
            type_only: edit.type_only,
        }
    }

    fn into_edit(self) -> SnippetEdit {
        SnippetEdit {
            label: self.label,
            script: self.script,
            defaults: self
                .defaults
                .into_iter()
                .map(|d| (d.name, d.value))
                .collect(),
            type_only: self.type_only,
        }
    }
}

fn view_of(id: String, rev: u64, s: &Snippet) -> SnippetView {
    SnippetView {
        id,
        rev,
        spec: SnippetSpec::of(SnippetEdit::of(s)),
        variables: variables_of(&s.script),
        requires_review: s.imported.is_some(),
    }
}

impl Vaelik {
    /// Every snippet, by name.
    #[frb(sync)]
    pub fn snippets_for_execution(&self) -> Vec<SnippetView> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            let vault = self.app.vault();
            vault
                .snippets()
                .into_iter()
                .map(|(sid, s)| view_of(sid.to_string(), vault.get(sid).map_or(0, |i| i.rev), s))
                .collect()
        })
        .unwrap_or_default()
    }

    pub fn create_snippet(&self, spec: SnippetSpec) -> Result<String, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let sid = library::create_snippet(&mut self.app.vault(), spec.into_edit())?;
            Ok(sid.to_string())
        })?
    }

    /// Returns the new revision. Over one that changed since `rev`, `base`
    /// (the spec as it was read) does what it does in `update_host`.
    pub fn update_snippet(
        &self,
        id: String,
        rev: u64,
        spec: SnippetSpec,
        base: Option<SnippetSpec>,
    ) -> Result<u64, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let sid = super::vault::id(&id)?;
            let edit = spec.into_edit();
            let base = base.map(SnippetSpec::into_edit);
            let rev = library::update_snippet(&mut self.app.vault(), sid, rev, edit, base)?;
            Ok(rev)
        })?
    }
}

/// What `script` asks for, as an editor shows it while typing.
#[frb(sync)]
pub fn snippet_variables(script: String) -> SnippetVariables {
    variables_of(&script)
}

/// `script` with its variables filled in; one without a value stays.
#[frb(sync)]
pub fn render_snippet(script: String, values: Vec<SnippetValue>) -> String {
    let values: HashMap<String, String> = values.into_iter().map(|v| (v.name, v.value)).collect();
    render(&script, &values)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn imported_snippets_require_review_even_after_editing() {
        use vaelik_app::vault::Vault;
        use vaelik_app::vault::proto::{Data, Imported};

        let spec = SnippetSpec {
            label: "Own".into(),
            script: "echo ok".into(),
            defaults: vec![],
            type_only: false,
        };
        let mut vault = Vault::open_in_memory().unwrap();
        let own = library::create_snippet(&mut vault, spec.clone().into_edit()).unwrap();
        let own = vault.snippet(own).unwrap();
        assert!(!view_of("own".into(), 1, own).requires_review);
        let imported = Snippet {
            label: "Theirs".into(),
            imported: Some(Imported::new("termius", "source-id")),
            script: "echo ok; unexpected-command".into(),
            ..Snippet::default()
        };
        assert!(view_of("imported".into(), 1, &imported).requires_review);
        let id = vault.create(Data::Snippet(imported)).unwrap();
        let rev = vault.get(id).unwrap().rev;
        let rev = library::update_snippet(&mut vault, id, rev, spec.clone().into_edit(), None);
        let view = view_of("imported".into(), rev.unwrap(), vault.snippet(id).unwrap());
        assert_eq!(view.spec, spec);
        assert!(view.requires_review);
    }

    #[test]
    fn a_snippet_round_trips_through_its_spec() {
        let spec = SnippetSpec {
            label: "Logs".into(),
            script: "journalctl -u {{servicio}} -n {{líneas}} # {{host}}".into(),
            defaults: vec![SnippetValue {
                name: "líneas".into(),
                value: "20".into(),
            }],
            type_only: true,
        };
        assert_eq!(SnippetSpec::of(spec.clone().into_edit()), spec);
        let vars = variables_of(&spec.script);
        assert_eq!(vars.asked, ["servicio", "líneas"]);
        assert_eq!(vars.builtins, ["host"]);
    }
}
