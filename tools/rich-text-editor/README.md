# Rich text editor assets

`VikuRichTextEditor` bundles the HTML, CSS, generated JavaScript, and license
notices. Xcode and SwiftPM use those resources directly.

The build also generates the code highlighter that `VikuDesignSystem` runs in
JavaScriptCore to color code blocks outside the editor. Both share
`src/code-highlighter.js`, so a block looks the same while reading and editing.
To add a language, import it there, add it to `TiptapCodeLanguage`, and check
how much both bundles grow: every language adds to the app's size.

From this directory, install the pinned dependencies, run the preservation
tests, and regenerate the checked-in JavaScript and notices:

```sh
npm ci --ignore-scripts
npm test
npm run build
```

Commit the generated files with their source changes. Run
`swift test --package-path Packages/VikuRichTextEditor` from the repository
root to exercise the bundle and native bridge in WebKit.

The compatibility tests use representative Vikunja HTML and assert preserved
content and metadata across edits.
