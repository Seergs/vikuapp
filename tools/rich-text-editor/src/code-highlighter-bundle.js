// Entry point of the build that `CodeHighlighter` runs in JavaScriptCore.
import { highlight } from './code-highlighter.js'

globalThis.vikuHighlight = highlight
