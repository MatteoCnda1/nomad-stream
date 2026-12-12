// Page télé (public/tv/) : JavaScript ES5 et CSS sans fonctions récentes, sinon elle ne se lance
// pas sur une télé Samsung 2017 (Chrome 47). Lancé par « npm test ».
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { parse } from "@babel/parser";

const dir = new URL("../public/tv/", import.meta.url);
const read = (name: string) => readFileSync(new URL(name, dir), "utf8");

// Syntaxe postérieure à ES5 (Chrome 47 n'a ni let/const hors mode strict, ni classes, ni async…)
const MODERN_NODES = new Set([
  "ArrowFunctionExpression", "ClassDeclaration", "ClassExpression", "TemplateLiteral",
  "TaggedTemplateExpression", "SpreadElement", "RestElement", "ObjectPattern", "ArrayPattern",
  "AssignmentPattern", "ForOfStatement", "AwaitExpression", "YieldExpression", "OptionalMemberExpression",
  "OptionalCallExpression", "ImportDeclaration", "ExportNamedDeclaration", "ExportDefaultDeclaration",
  "MetaProperty", "Super", "ObjectMethod",
]);

type Node = { type: string; loc?: { start: { line: number } }; [key: string]: unknown };

function modernSyntax(source: string): string[] {
  const ast = parse(source, { sourceType: "script", errorRecovery: false });
  const found: string[] = [];
  const visit = (node: unknown) => {
    if (!node || typeof node !== "object") return;
    if (Array.isArray(node)) return node.forEach(visit);
    const n = node as Node;
    if (typeof n.type === "string") {
      const line = n.loc?.start.line;
      if (MODERN_NODES.has(n.type)) found.push(`${n.type} ligne ${line}`);
      if (n.type === "VariableDeclaration" && n.kind !== "var") found.push(`${n.kind} ligne ${line}`);
      if ((n.type === "FunctionDeclaration" || n.type === "FunctionExpression") && (n.async || n.generator)) {
        found.push(`fonction async/générateur ligne ${line}`);
      }
      if (n.type === "LogicalExpression" && n.operator === "??") found.push(`?? ligne ${line}`);
      if (n.type === "BinaryExpression" && n.operator === "**") found.push(`** ligne ${line}`);
      if (n.type === "ObjectProperty" && (n.shorthand || n.computed)) found.push(`propriété abrégée ligne ${line}`);
    }
    for (const key of Object.keys(n)) {
      if (key !== "loc" && key !== "start" && key !== "end") visit(n[key]);
    }
  };
  visit(ast.program);
  return found;
}

// Fonctions absentes de Chrome 47
const MODERN_APIS = [
  /\bURLSearchParams\b/, /\.padStart\(/, /\.padEnd\(/, /\bIntersectionObserver\b/, /\bResizeObserver\b/,
  /\bAbortController\b/, /Object\.(entries|values|fromEntries)\(/, /querySelectorAll\([^)]*\)\.forEach/,
  /\.(append|prepend|replaceWith|replaceChildren)\(/, /\.scrollTo\(\{/, /\bfetch\(/,
];

test("tv.js n'utilise que la syntaxe ES5", () => {
  assert.deepEqual(modernSyntax(read("tv.js")), []);
});

// Code sans ses commentaires (qui peuvent citer ces fonctions)
function withoutComments(source: string): string {
  let out = source;
  for (const c of parse(source, { sourceType: "script" }).comments ?? []) {
    out = out.slice(0, c.start!) + " ".repeat(c.end! - c.start!) + out.slice(c.end!);
  }
  return out;
}

test("tv.js n'utilise pas de fonction absente des télés 2017", () => {
  const source = withoutComments(read("tv.js"));
  assert.deepEqual(MODERN_APIS.filter((re) => re.test(source)).map(String), []);
});

test("tv.css se passe des variables CSS, de grid, de gap et de rgb() à espaces", () => {
  const css = read("tv.css").replace(/\/\*[\s\S]*?\*\//g, "");
  const bad = [/var\(--/, /--[\w-]+\s*:/, /display:\s*grid/, /\bgap\s*:/, /rgba?\(\s*\d+\s+\d+/, /\binset\s*:/, /aspect-ratio/, /\bclamp\(/];
  assert.deepEqual(bad.filter((re) => re.test(css)).map(String), []);
});

test("la page télé charge ses fichiers par des chemins relatifs", () => {
  const html = read("index.html");
  assert.match(html, /src="tv\.js/);
  assert.match(html, /href="tv\.css/);
  assert.doesNotMatch(html, /type="module"/);
});
