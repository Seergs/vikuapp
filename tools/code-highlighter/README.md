# Code highlighter

`VikuDesignSystem` bundles the generated JavaScript and its license notices to
color the code blocks in descriptions and comments. `CodeHighlighter` runs it
in JavaScriptCore.

From this directory, install the pinned dependencies, run the tests, and
regenerate the checked-in files:

```sh
npm ci --ignore-scripts
npm test
npm run build
```

Commit the generated files with their source changes. To add a language, import
it in `src/highlighter.js` and check how much the bundle grows: every language
adds to the app's size.
