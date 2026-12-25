// One entry in a JSON settings file of somebody else's: reads it, puts it in or takes it out. Everything else in the file, also comments and the way it is
// written, stays as it is to the letter. For macOS's own osascript, so nothing has to be installed.
//   osascript -l JavaScript entry.js get    file key…            the program that the entry starts, or nothing
//   osascript -l JavaScript entry.js put    file key… value      the new text of the file, on standard output
//   osascript -l JavaScript entry.js remove file key…            the same
ObjC.import("Foundation")

// The value and where it stands. Comments and a comma after the last one are allowed, as in the settings of VS Code and OpenCode.
function parse(text) {
    let at = 0
    const fail = what => { throw new Error(what + " at character " + at) }
    function space() {
        for (;;) {
            while (at < text.length && " \t\r\n\uFEFF".includes(text[at])) at++
            if (text.startsWith("//", at)) { while (at < text.length && text[at] !== "\n") at++ }
            else if (text.startsWith("/*", at)) { const end = text.indexOf("*/", at + 2); if (end < 0) fail("a comment without an end"); at = end + 2 }
            else return
        }
    }
    function string() {
        const from = at
        if (text[at++] !== '"') fail("no text")
        while (text[at] !== '"') { if (at >= text.length) fail("a text without an end"); at += text[at] === "\\" ? 2 : 1 }
        return JSON.parse(text.slice(from, ++at))
    }
    function value() {
        space()
        const node = { from: at }
        const c = text[at]
        if (c === "{" || c === "[") {
            const isObject = c === "{", close = isObject ? "}" : "]"
            node.members = []; node.value = isObject ? {} : []; node.isObject = isObject
            at++
            for (;;) {
                space()
                if (text[at] === close) break
                const m = { from: at }
                if (isObject) { m.key = string(); space(); if (text[at++] !== ":") fail("no colon") }
                m.node = value(); m.to = at
                if (isObject) Object.defineProperty(node.value, m.key, { value: m.node.value, enumerable: true, configurable: true, writable: true })
                else node.value.push(m.node.value)
                node.members.push(m)
                space()
                if (text[at] === ",") { m.comma = at++; continue }
                if (text[at] !== close) fail("no comma")
            }
            at++
        } else if (c === '"') node.value = string()
        else {
            const word = /^(true|false|null|-?\d+(\.\d+)?([eE][+-]?\d+)?)/.exec(text.slice(at, at + 60))
            if (!word) fail("something that isn't JSON")
            at += word[0].length; node.value = JSON.parse(word[0])
        }
        node.to = at
        return node
    }
    const root = value()
    space()
    if (at !== text.length) fail("something after the end")
    if (!root.isObject) fail("no object")
    return root
}

const has = (o, k) => o !== null && typeof o === "object" && Object.prototype.hasOwnProperty.call(o, k)
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
const lineStart = (text, at) => at === 0 ? 0 : text.lastIndexOf("\n", at - 1) + 1
// What stands before something in its line, if that is only space. Null when it doesn't begin a line of its own.
function indent(text, at) { const from = lineStart(text, at), before = text.slice(from, at); return from > 0 && /^\s*$/.test(before) ? before : null }

function put(text, keys, value) {
    const root = parse(text)
    let node = root, i = 0
    while (i < keys.length - 1 && has(node.value, keys[i])) {
        node = node.members.filter(m => m.key === keys[i]).pop().node; i++
        if (!node.isObject) throw new Error('"' + keys[i - 1] + '" isn\'t an object')
    }
    if (has(node.value, keys[i])) throw new Error('"' + keys[i] + '" is there already')
    let v = value
    for (let k = keys.length - 1; k > i; k--) v = { [keys[k]]: v }
    const unit = (root.members.length ? indent(text, root.members[0].from) : null) || "  "
    const written = (own, lines) => '"' + keys[i] + '": ' + (lines ? JSON.stringify(v, null, unit).replace(/\n/g, "\n" + own) : JSON.stringify(v))
    const last = node.members[node.members.length - 1]
    let out
    if (last) {
        const own = indent(text, last.from), end = last.comma === undefined ? last.to : last.comma + 1
        out = text.slice(0, end) + (last.comma === undefined ? "," : "") + (own === null ? " " : "\n" + own) + written(own, own !== null) + (last.comma === undefined ? "" : ",") + text.slice(end)
    } else {
        // An empty object. What stands in it, a comment for example, stays.
        const outer = /^\s*/.exec(text.slice(lineStart(text, node.from), node.from))[0], inside = text.slice(node.from + 1, node.to - 1)
        out = text.slice(0, node.from + 1) + "\n" + outer + unit + written(outer + unit, true) + (/^\s*$/.test(inside) ? "\n" + outer : inside) + text.slice(node.to - 1)
    }
    // Only when it says what it should, and nothing else has changed.
    const wanted = JSON.parse(JSON.stringify(root.value))
    let o = wanted
    for (const k of keys.slice(0, -1)) { if (!has(o, k)) o[k] = {}; o = o[k] }
    o[keys[keys.length - 1]] = value
    if (!same(parse(out).value, wanted)) throw new Error("the new text would not be right")
    return out
}

function remove(text, keys) {
    const root = parse(text)
    let node = root
    for (const k of keys.slice(0, -1)) { if (!has(node.value, k)) return text; node = node.members.filter(m => m.key === k).pop().node }
    const n = (node.members || []).findIndex(m => m.key === keys[keys.length - 1])
    if (n < 0) return text
    const m = node.members[n], before = node.members[n - 1], own = indent(text, m.from)
    // Cut only our entry and the comma that belonged to it, leaving any comments around it untouched.
    const afterComma = m.comma === undefined ? m.to : m.comma + 1
    const lineEnd = (() => { const i = text.indexOf("\n", afterComma); return i < 0 ? text.length : i })()
    const restOfLine = text.slice(afterComma, lineEnd)
    const hasCodeOnLine = !/^[ \t\r]*(\/\/[^\n]*)?$/.test(restOfLine)
    let from = m.from
    if (own !== null && !hasCodeOnLine) { const nl = m.from - own.length - 1; from = nl > 0 && text[nl - 1] === "\r" ? nl - 1 : nl }
    let out
    if (m.comma !== undefined) {
        let after = m.comma + 1
        if (own === null || hasCodeOnLine) while (after < text.length && (text[after] === " " || text[after] === "\t")) after++
        if (/^[ \t]*$/.test(text.slice(m.to, m.comma))) out = text.slice(0, from) + text.slice(after)
        else out = text.slice(0, from) + text.slice(m.to, m.comma) + text.slice(after)
    } else if (before) {
        if ((own === null || hasCodeOnLine) && from > before.comma + 1 && text[from - 1] === " ") from--
        out = text.slice(0, before.comma) + text.slice(before.comma + 1, from) + text.slice(m.to)
    } else {
        out = text.slice(0, from) + text.slice(m.to)
    }
    const wanted = JSON.parse(JSON.stringify(root.value))
    let o = wanted
    for (const k of keys.slice(0, -1)) o = o[k]
    delete o[keys[keys.length - 1]]
    if (!same(parse(out).value, wanted)) throw new Error("the new text would not be right")
    return out
}

function run(argv) {
    const [what, file, ...rest] = argv
    const data = $.NSFileManager.defaultManager.contentsAtPath(file)
    // NSString's UTF-8 decoder strips a leading BOM, so check the raw bytes first and restore it on write.
    const hasBom = !data.isNil() && data.length >= 3 && data.subdataWithRange($.NSMakeRange(0, 3)).base64EncodedStringWithOptions(0).js === "77u/"
    const text = data.isNil() ? "" : $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js
    if (text === undefined) throw new Error("it isn't UTF-8")
    const body = text.startsWith("\uFEFF") ? text.slice(1) : text
    const full = /^\s*$/.test(body) ? "{}\n" : body
    let out = ""
    if (what === "get") {
        let o = parse(full).value
        for (const k of rest) { if (!has(o, k)) return; o = o[k] }
        const c = has(o, "command") ? (Array.isArray(o.command) ? o.command[0] : o.command) : undefined
        out = typeof c === "string" && c !== "" ? c : "(something else)"
    } else if (what === "has") {
        let o = parse(full).value
        for (const k of rest) { if (!has(o, k)) return; o = o[k] }
        out = o !== null && typeof o === "object" && !Array.isArray(o) ? "1" : ""
    } else if (what === "put") out = put(full, rest.slice(0, -1), JSON.parse(rest[rest.length - 1]))
    else if (what === "remove") out = remove(full, rest)
    else throw new Error("get, has, put or remove")
    const stdout = $.NSFileHandle.fileHandleWithStandardOutput
    if (hasBom && (what === "put" || what === "remove")) stdout.writeData($.NSData.alloc.initWithBase64EncodedStringOptions("77u/", 0))
    stdout.writeData($(out).dataUsingEncoding($.NSUTF8StringEncoding))
}
