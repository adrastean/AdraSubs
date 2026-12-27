use mlua::{ChunkMode, Function, HookTriggers, Lua, Result, StdLib, Table, VmState};
use std::time::{Duration, Instant};

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MacroLine {
    pub text: String,
    pub style: String,
    pub actor: String,
    pub effect: String,
    pub layer: i32,
    pub start_time: i64,
    pub end_time: i64,
}

#[derive(uniffi::Record)]
pub struct MacroResult {
    pub lines: Vec<MacroLine>,
    pub error: String,
}

#[uniffi::export]
pub fn run_macro(source: String, lines: Vec<MacroLine>, selected: Vec<u32>) -> MacroResult {
    match execute(&source, &lines, &selected) {
        Ok(lines) => MacroResult { lines, error: String::new() },
        Err(error) => MacroResult { lines: vec![], error: error.to_string().chars().take(500).collect() },
    }
}

fn execute(source: &str, lines: &[MacroLine], selected: &[u32]) -> Result<Vec<MacroLine>> {
    if source.len() > 128 * 1024 || lines.len() > 50_000 {
        return Err(mlua::Error::runtime("Input limit exceeded"));
    }
    let lua = Lua::new_with(
        StdLib::STRING | StdLib::TABLE | StdLib::MATH | StdLib::UTF8,
        Default::default(),
    )?;
    lua.set_memory_limit(32 * 1024 * 1024)?;
    let env = lua.create_table()?;
    let globals = lua.globals();
    for name in ["assert", "error", "ipairs", "pairs", "next", "select", "tonumber",
                 "tostring", "type", "string", "table", "math", "utf8"] {
        env.set(name, globals.get::<mlua::Value>(name)?)?;
    }
    globals.get::<Table>("string")?.set("dump", mlua::Value::Nil)?;
    let subs = lua.create_table()?;
    let mut allowed = vec![false; lines.len()];
    for &i in selected {
        if i == 0 || i as usize > lines.len() {
            return Err(mlua::Error::runtime("Invalid selection"));
        }
        allowed[i as usize - 1] = true;
    }
    for (index, line) in lines.iter().enumerate() {
        let row = lua.create_table()?;
        row.set("class", "dialogue")?;
        row.set("comment", false)?;
        row.set("text", line.text.as_str())?;
        row.set("style", line.style.as_str())?;
        row.set("actor", line.actor.as_str())?;
        row.set("effect", line.effect.as_str())?;
        row.set("layer", line.layer)?;
        row.set("start_time", line.start_time)?;
        row.set("end_time", line.end_time)?;
        subs.set(index + 1, row)?;
    }
    let selection = lua.create_sequence_from(selected.iter().copied())?;
    env.set("subs", subs.clone())?;
    env.set("sel", selection.clone())?;
    env.set("active", selected.first().copied())?;
    let invoke: Function = lua.load(r#"
        local macro
        aegisub = {}
        function aegisub.register_macro(name, description, fn)
            assert(not macro and type(fn) == 'function', 'Expected one macro')
            macro = fn
        end
        return function()
            if macro then macro(subs, sel, active) end
        end
    "#).set_environment(env.clone()).eval()?;
    let start = Instant::now();
    lua.set_hook(HookTriggers::new().every_nth_instruction(5000), move |_, _| {
        if start.elapsed() > Duration::from_secs(2) {
            return Err(mlua::Error::runtime("Lua time limit exceeded"));
        }
        Ok(VmState::Continue)
    })?;
    lua.load(source).set_name("macro").set_mode(ChunkMode::Text).set_environment(env).exec()?;
    invoke.call::<()>(())?;
    if subs.raw_len() != lines.len() {
        return Err(mlua::Error::runtime("Adding or removing rows is not supported"));
    }
    let mut result = Vec::with_capacity(lines.len());
    let mut bytes = 0;
    for (index, line) in lines.iter().enumerate() {
        if !allowed[index] {
            result.push(line.clone());
            continue;
        }
        let row: Table = subs.raw_get(index + 1)?;
        let mut read = |key: &str| -> Result<String> {
            let s: mlua::String = row.raw_get(key)?;
            bytes += s.as_bytes().len();
            if bytes > 16 * 1024 * 1024 || s.as_bytes().len() > 256 * 1024 {
                return Err(mlua::Error::runtime("Output limit exceeded"));
            }
            let value = s.to_str()?.to_string();
            if value.contains(['\0', '\r', '\n']) || (key != "text" && value.contains(',')) {
                return Err(mlua::Error::runtime("Invalid ASS field"));
            }
            Ok(value)
        };
        let updated = MacroLine {
            text: read("text")?,
            style: read("style")?,
            actor: read("actor")?,
            effect: read("effect")?,
            layer: row.raw_get("layer")?,
            start_time: row.raw_get("start_time")?,
            end_time: row.raw_get("end_time")?,
        };
        if updated.style.is_empty() || updated.layer < 0 || updated.start_time < 0
            || updated.end_time > 3_599_999_990 || updated.start_time / 10 >= updated.end_time / 10 {
            return Err(mlua::Error::runtime("Invalid style, layer or timing"));
        }
        result.push(updated);
    }
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> MacroLine {
        MacroLine {
            text: "Hello".into(), style: "Default".into(), actor: String::new(),
            effect: String::new(), layer: 0, start_time: 100, end_time: 1100,
        }
    }

    #[test]
    fn selected_macro() {
        let result = execute(r#"
            aegisub.register_macro("Test","", function(subs, sel)
                subs[1].text = "ignore"
                for _, i in ipairs(sel) do
                    subs[i].text = string.upper(subs[i].text)
                    subs[i].end_time = subs[i].end_time + 200
                end
            end)
        "#, &[sample(), sample()], &[2]).unwrap();
        assert_eq!(result[0], sample());
        assert_eq!(result[1].text, "HELLO");
        assert_eq!(result[1].end_time, 1300);
    }

    #[test]
    fn restricted_environment_and_validation() {
        execute("assert(not os and not io and not require and not load and not debug and not pcall)",
                &[sample()], &[1]).unwrap();
        for source in ["subs[1].end_time = 0", "subs[1].actor = 'a,b'", "subs[1].text = string.rep('a', 40000000)", "while true do end"] {
            assert!(execute(source, &[sample()], &[1]).is_err());
        }
    }
}
