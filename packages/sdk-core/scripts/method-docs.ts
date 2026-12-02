import { readdirSync, readFileSync } from 'node:fs'
import path from 'node:path'
import ts from '@typescript/typescript6'
import { parse } from 'yaml'

/**
 * Writes the `@example` and `@see` tags of every SDK client method, so what an
 * editor shows on hover cannot drift from the type-checked examples and the
 * API reference:
 *
 * - `@example` is the `// region:example` body of the file under `examples/`
 *   whose first call is the method (the code the API reference shows).
 * - `@see` links the method's page in the API reference, found from the HTTP
 *   verb and path the method requests.
 *
 * Hand-written description and other tags are kept. On a method that has an
 * example file, every `@example` is replaced; elsewhere a hand-written
 * `@example` stays.
 */

type Api = 'store' | 'admin' | 'seller'

const CLIENTS: Record<Api, { file: string; className: string; docsDirectory: string }> = {
  store: { file: 'src/store-client.ts', className: 'StoreClient', docsDirectory: 'store-api' },
  admin: { file: 'src/admin-client.ts', className: 'AdminClient', docsDirectory: 'admin-api' },
  seller: { file: 'src/seller-client.ts', className: 'SellerClient', docsDirectory: 'seller-api' },
}

const DOCS_URL = 'https://spreecommerce.org/docs/api-reference'
const HTTP_METHODS = ['get', 'post', 'put', 'patch', 'delete']
const REGION = /^[ \t]*\/\/\s*region:example\s*\n([\s\S]*?)^[ \t]*\/\/\s*endregion:example/m

interface ClientMethod {
  /** `carts.items.create` */
  name: string
  /** The node the JSDoc sits on. */
  docNode: ts.Node
  /** `POST /carts/{}/items` */
  endpoint?: string
}

export interface MethodDocsResult {
  /** The client file's path, relative to the package. */
  file: string
  current: string
  generated: string
  methods: number
  withExample: number
  withLink: number
  /** Examples whose call matches nothing on the client, as `file: call`. */
  unmatchedExamples: string[]
}

export function renderMethodDocs(api: Api, packageDir: string): MethodDocsResult {
  const client = CLIENTS[api]
  const clientPath = path.join(packageDir, client.file)
  const current = readFileSync(clientPath, 'utf8')
  const sourceFile = ts.createSourceFile(clientPath, current, ts.ScriptTarget.Latest, true)
  const { methods, helperBuilt } = collectMethods(sourceFile, client.className)
  const methodNames = new Set(methods.map((method) => method.name))
  const { examples, unmatched } = loadExamples(
    path.join(packageDir, 'examples'),
    methodNames,
    helperBuilt,
  )
  const operations = loadOperations(path.join(packageDir, `../../docs/api-reference/${api}.yaml`))

  const edits: { start: number; end: number; text: string }[] = []
  let withExample = 0
  let withLink = 0

  for (const method of methods) {
    const example = examples.get(method.name)
    const operation = method.endpoint ? operations.get(method.endpoint) : undefined
    if (example) withExample++
    if (operation) withLink++

    const url =
      operation &&
      `${DOCS_URL}/${client.docsDirectory}/${slug(operation.tag)}/${slug(operation.summary)}`
    const edit = docEdit(sourceFile, method.docNode, example, url)
    if (edit) edits.push(edit)
  }

  let generated = current
  for (const edit of edits.sort((a, b) => b.start - a.start)) {
    generated = generated.slice(0, edit.start) + edit.text + generated.slice(edit.end)
  }

  return {
    file: client.file,
    current,
    generated,
    methods: methods.length,
    withExample,
    withLink,
    unmatchedExamples: unmatched,
  }
}

// --- Client methods ---------------------------------------------------------

function collectMethods(sourceFile: ts.SourceFile, className: string) {
  const methods: ClientMethod[] = []
  // Resources a shared helper builds (`products.customFields`) and client
  // methods that return one (`customFields(type, id)`). Their docs sit on the
  // helper, so examples calling them are not injected.
  const helperBuilt: string[] = []
  const interfaces = new Map<string, ts.InterfaceDeclaration>()
  let clientClass: ts.ClassDeclaration | undefined

  for (const statement of sourceFile.statements) {
    if (ts.isInterfaceDeclaration(statement)) interfaces.set(statement.name.text, statement)
    if (ts.isClassDeclaration(statement) && statement.name?.text === className)
      clientClass = statement
  }
  if (!clientClass) throw new Error(`No class ${className} in ${sourceFile.fileName}`)

  const walk = (
    object: ts.ObjectLiteralExpression,
    prefix: string,
    docs?: ts.InterfaceDeclaration,
  ) => {
    for (const property of object.properties) {
      if (!property.name || !ts.isIdentifier(property.name)) continue
      const name = `${prefix}.${property.name.text}`
      const value = ts.isPropertyAssignment(property) ? unwrap(property.initializer) : property

      if (
        ts.isArrowFunction(value) ||
        ts.isFunctionExpression(value) ||
        ts.isMethodDeclaration(value)
      ) {
        const docNode = docs?.members.find(
          (member) =>
            member.name &&
            ts.isIdentifier(member.name) &&
            member.name.text === property.name?.getText(),
        )
        methods.push({ name, docNode: docNode ?? property, endpoint: requestedEndpoint(value) })
      } else if (ts.isObjectLiteralExpression(value)) {
        walk(value, name)
      } else if (ts.isCallExpression(value)) {
        helperBuilt.push(name)
      }
    }
  }

  for (const member of clientClass.members) {
    if (ts.isMethodDeclaration(member) && ts.isIdentifier(member.name) && !member.modifiers) {
      helperBuilt.push(member.name.text)
    }
    if (!ts.isPropertyDeclaration(member) || !member.initializer || !ts.isIdentifier(member.name))
      continue
    const name = member.name.text
    const value = unwrap(member.initializer)

    if (ts.isObjectLiteralExpression(value)) {
      walk(value, name)
    } else if (ts.isCallExpression(value) && value.expression.getText() === 'Object.assign') {
      // `me: MeResource = Object.assign(fn, { get, update })`: editors show
      // the interface's docs, so they go there.
      const object = value.arguments.find(ts.isObjectLiteralExpression)
      const type =
        member.type && ts.isTypeReferenceNode(member.type) ? member.type.typeName.getText() : ''
      if (object) walk(object, name, interfaces.get(type))
    } else if (ts.isCallExpression(value)) {
      helperBuilt.push(name)
    }
  }

  return { methods, helperBuilt }
}

function unwrap(node: ts.Expression): ts.Expression {
  while (
    ts.isParenthesizedExpression(node) ||
    ts.isAsExpression(node) ||
    ts.isSatisfiesExpression(node)
  ) {
    node = node.expression
  }
  return node
}

/** The first `this.request('VERB', path)` in the method, as `VERB /path/{}`. */
function requestedEndpoint(method: ts.Node): string | undefined {
  let endpoint: string | undefined

  const visit = (node: ts.Node) => {
    if (endpoint) return
    if (
      ts.isCallExpression(node) &&
      node.expression.getText() === 'this.request' &&
      node.arguments.length >= 2 &&
      ts.isStringLiteral(node.arguments[0])
    ) {
      const route = routeTemplate(node.arguments[1])
      if (route) endpoint = `${node.arguments[0].text} ${route}`
      return
    }
    ts.forEachChild(node, visit)
  }
  visit(method)

  return endpoint
}

function routeTemplate(node: ts.Expression): string | undefined {
  if (ts.isStringLiteral(node) || ts.isNoSubstitutionTemplateLiteral(node)) return node.text
  if (ts.isTemplateExpression(node)) {
    return node.head.text + node.templateSpans.map((span) => `{}${span.literal.text}`).join('')
  }
  return undefined
}

// --- Examples ---------------------------------------------------------------

interface Example {
  file: string
  body: string
}

function loadExamples(root: string, methodNames: Set<string>, helperBuilt: string[]) {
  const byMethod = new Map<string, Example[]>()
  const unmatched: string[] = []

  const files = readdirSync(root, { recursive: true, encoding: 'utf8' })
    .filter((file) => file.endsWith('.ts'))
    .sort()

  for (const file of files) {
    const region = readFileSync(path.join(root, file), 'utf8').match(REGION)?.[1]
    if (!region?.trim()) continue

    const body = dedent(region)
    const code = body.replace(/^\s*\/\/.*$/gm, '')
    const call = code.match(/\bclient\.([\w.]+)\s*[(<]/)?.[1]
    if (!call) continue
    if (!methodNames.has(call)) {
      const helper = helperBuilt.some((name) => call === name || call.startsWith(`${name}.`))
      if (!helper) unmatched.push(`${file}: client.${call}`)
      continue
    }
    byMethod.set(call, [...(byMethod.get(call) ?? []), { file, body }])
  }

  // Several examples can start with the same call (`imports/get.ts` and
  // `imports/download.ts` both read the import); the one named after the
  // method documents it.
  const examples = new Map<string, Example>()
  for (const [method, candidates] of byMethod) {
    const action = method.split('.').pop()
    const named = candidates.find(
      (example) => camelize(path.basename(example.file, '.ts')) === action,
    )
    examples.set(method, named ?? candidates[0])
  }

  return { examples, unmatched }
}

function dedent(text: string): string {
  const lines = text.replace(/\s+$/, '').split('\n')
  const indent = Math.min(
    ...lines.filter((line) => line.trim()).map((line) => line.match(/^[ \t]*/)?.[0].length ?? 0),
  )
  return lines
    .map((line) => line.slice(indent))
    .join('\n')
    .trim()
}

function camelize(name: string): string {
  return name.replace(/[-_](\w)/g, (_, letter: string) => letter.toUpperCase())
}

// --- API reference ----------------------------------------------------------

/** Operations by `VERB /path/{}`, with the API prefix dropped. */
function loadOperations(specPath: string) {
  const spec = parse(readFileSync(specPath, 'utf8'))
  const operations = new Map<string, { tag: string; summary: string }>()

  for (const [route, items] of Object.entries<
    Record<string, { tags?: string[]; summary?: string }>
  >(spec.paths)) {
    const template = route.replace(/^\/api\/v3\/\w+/, '').replace(/\{[^}]+\}/g, '{}')
    for (const [verb, operation] of Object.entries(items)) {
      if (!HTTP_METHODS.includes(verb) || !operation.tags?.[0] || !operation.summary) continue
      operations.set(`${verb.toUpperCase()} ${template}`, {
        tag: operation.tags[0],
        summary: operation.summary,
      })
    }
  }

  return operations
}

/** The docs site's page slug for a tag or an operation summary. */
function slug(text: string): string {
  return text
    .toLowerCase()
    .replace(/['’]/g, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-|-$/g, '')
}

// --- JSDoc ------------------------------------------------------------------

function docEdit(
  sourceFile: ts.SourceFile,
  node: ts.Node,
  example: Example | undefined,
  url?: string,
) {
  const text = sourceFile.text
  const start = node.getStart(sourceFile)
  const indent = text.slice(text.lastIndexOf('\n', start - 1) + 1, start)
  const comment = ts
    .getLeadingCommentRanges(text, node.getFullStart())
    ?.filter((range) => text.slice(range.pos, range.pos + 3) === '/**')
    .pop()

  const lines = comment ? commentLines(text.slice(comment.pos, comment.end)) : []
  const kept = withoutGeneratedTags(lines, Boolean(example))

  while (kept.length && !kept[kept.length - 1].trim()) kept.pop()
  const generated: string[] = []
  if (example) generated.push('@example', '```ts', ...example.body.split('\n'), '```')
  if (url) generated.push(`@see {@link ${url} | API reference}`)

  // Nothing to write: leave the comment as it is, unless it only held a link
  // to an operation the API reference no longer has.
  if (!generated.length) {
    if (!comment || kept.length === lines.length) return undefined
    if (!kept.length) return { start: comment.pos, end: start, text: '' }
  }
  // A blank line between the description and the first tag.
  if (generated.length && kept.length && !hasTags(kept)) kept.push('')

  const body = [...kept, ...generated]
    .map((line) => (line ? `${indent} * ${line.replaceAll('*/', '*\\/')}` : `${indent} *`))
    .join('\n')
  const docText = `/**\n${body}\n${indent} */`

  return comment
    ? { start: comment.pos, end: comment.end, text: docText }
    : { start, end: start, text: `${docText}\n${indent}` }
}

function commentLines(comment: string): string[] {
  const inner = comment.replace(/^\/\*\*/, '').replace(/\*\/$/, '')
  const lines = inner.split('\n').map((line) => line.replace(/^\s*(\* ?)?/, '').replace(/\s+$/, ''))
  while (lines.length && !lines[0].trim()) lines.shift()
  while (lines.length && !lines[lines.length - 1].trim()) lines.pop()
  return lines
}

function hasTags(lines: string[]): boolean {
  return splitTags(lines).some((block) => block.tag)
}

function splitTags(lines: string[]) {
  const blocks: { tag: string; lines: string[] }[] = [{ tag: '', lines: [] }]
  let fenced = false
  for (const line of lines) {
    if (!fenced && line.startsWith('@')) blocks.push({ tag: line.split(/\s/)[0], lines: [] })
    if (line.trim().startsWith('```')) fenced = !fenced
    blocks[blocks.length - 1].lines.push(line)
  }
  return blocks
}

/** Drops the tags this script writes: API reference links, and examples when there is a file for them. */
function withoutGeneratedTags(lines: string[], hasExample: boolean): string[] {
  return splitTags(lines)
    .filter(
      (block) =>
        !(block.tag === '@see' && block.lines[0].includes(DOCS_URL)) &&
        !(block.tag === '@example' && hasExample),
    )
    .flatMap((block) => block.lines)
}
