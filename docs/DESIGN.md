# Adel interface guide

Workspace sets the visual standard. Before changing a view, find its closest equivalent in the live Workspace and in the files below. Reuse its implementation. If two screens need a missing pattern, extract one component and give both screens the same behavior.

## Workspace references

![Dark Workspace with a project tree, search, tabs and toolbar](assets/workspace-dark.png)

![Light Workspace with the same controls](assets/workspace-light.png)

Compare the alignment of the title bar and sidebar, the contrast between surfaces, the weight of the borders and the amount of space between controls. The terminal palette belongs to the terminal. Use semantic interface colors for surrounding controls.

## Where to look

All paths below are relative to `Sources/Artel/Views`.

| For | Start with | Reuse |
| --- | --- | --- |
| Window structure and resizing | `ContentView.swift`, `WorkspaceView.swift` | Integrated title bar, flexible center, thin separators and compact footer |
| Navigation and search | `IslandsLayout.swift`, `SidebarView.swift`, `ProjectTree.swift` | `SidebarContent`, `SidebarActions`, `SidebarNewLabel`, `SidebarSearchField`, `SidebarRow` |
| Tools and tabs | `WorkspaceView.swift`, `SessionCard.swift` | `IconButtonStyle`, SF Symbols, selection and hover states |
| Page chrome and empty states | `WindowStyle.swift` | `windowToolbar()`, `windowFooter()`, `sheetHeader()`, `WindowTabStyle`, `WindowLinkStyle` and `WindowEmptyState` |
| Launch options | `TaskFields.swift` | `LaunchPickers` for the agent, model and permissions in both composers |
| Colors and status | `Design.swift`, `AffectComponents.swift` | `ArtelTheme`, `ProjectBadge`, status indicators and usage meters |
| Forms and actions | `WindowStyle.swift`, `WindowPicker.swift` | `windowForm()`, `WindowField`, `WindowPicker`, `WindowSegments`, `WindowCheckboxStyle`, `WindowButtonStyle` |
| Sheets and popovers | `WindowPanel.swift`, `Sheets.swift` | `adelSheet` and `adelPopover` inherit `windowControls()`. Apply it once at the root of a standalone auxiliary window. |

## Layout and typography

Use `WindowMetrics` in `WindowStyle.swift` for shared geometry in points and for recurring font styles. Keep the system font and respect user font settings in terminals, editors and previews. Use monospaced text for paths, commands, identifiers and numeric counters where alignment helps.

| Element | Reference |
| --- | --- |
| Title bar | Minimum 46 pt, 14 pt horizontal inset, 6 pt tool spacing |
| Sidebar | 360 pt default, 234 pt minimum when expanded, 36 pt collapsed, 12 pt inset, 8 pt between controls |
| Tabs and pickers | 32 pt high for one line, 13 pt medium text. Inline pickers use the 28 pt action height. |
| Action buttons | 28 pt regular, 23 pt compact, 6 pt corner radius |
| Composer headers | 50 pt minimum height, 18 pt inset, 15 pt semibold title |
| Task and archive titles | 18 pt semibold, 18 pt content inset |
| Icon buttons | 26 pt in the sidebar, 28 pt in the main toolbar |
| Search and footer | 28 pt high, 11 pt footer metadata |
| Form sections | 16 pt between sections, 12 pt horizontal and 7 pt vertical row padding |
| Labels and supporting text | 12 pt medium labels, 11 pt secondary text, 13 pt body text |

Use a single inset for adjacent rows. Let titles and paths compress before actions. Truncate paths in the middle and expose their full value on hover. At narrow widths move actions to a second row or use labeled icon buttons with help. Keep important actions reachable and allow explanations to wrap. Let the creation button fill the space up to the trailing sidebar tools.

## Surfaces and interactions

- Use `ArtelTheme.sidebar` for navigation, `surface` for content, `paneHeader` for auxiliary chrome and `workspace` for the terminal area. Separate regions with a divider or `hairline`. Reserve `windowBorder()` for controls and groups. Avoid nested decorative panels, gradients and extra shadows.
- Prefer `controlText` and `muted` for content and metadata. Use `accent` for selection, focus and the main action. Use `onSolid` on solid accent fills. Keep semantic colors for state and accompany them with a label or symbol.
- Use one prominent action per group. Match the size and baseline of its siblings. Use `IconButtonStyle` for standalone tools. Give each a descriptive label, help and a visible selected state where applicable. Preserve system menus, file panels and confirmation dialogs.
- Provide immediate pressed feedback, subtle hover, persistent selection, visible keyboard focus and clear disabled states. Keep keyboard shortcuts, default and cancel actions, VoiceOver labels and hit areas intact. Do not put a double-click gesture above buttons.
- Preserve lazy lists, view identity and editor state. Keep I/O and parsing off the main thread. Review the performance rules in the root instructions.
- Markdown previews receive semantic CSS variables from `MarkdownWebView.previewStyle` during initial rendering. Extend that mapping for new colors. Use the same inset in the preview and in the native task header. Keep code highlighting and diagram rendering independent.

## Verification

Run `scripts/test.sh`. Render the development executable against disposable projects with separate `ARTEL_HOME`, `KIMI_CODE_HOME`, `CODEX_HOME` and `TMUX_TMPDIR`. Use `ARTEL_DEBUG_SCRIPT` and `ARTEL_DEBUG_LOG` as described in the root instructions and `Sources/Artel/DebugSnapshot.swift`. Never use personal data for reference images.

1. Capture the affected screen and its closest Workspace equivalent at the same scale in light and dark appearances.
2. Check the minimum window size (1000 × 600), a wider window and both ends of the sidebar range. Include empty lists, long project names, filled forms and disabled actions.
3. Check tab order, shortcuts, Return, Escape, hover, selection and focus. Confirm that resize and repeated clicks respond immediately.
4. Compare spacing, contrast, truncation and action placement. Fix discrepancies at the shared component when possible. Keep the reference images stable unless an approved Workspace change requires replacing them.

The reference images use a 1180 × 720 window with a 300 pt sidebar, three disposable projects, four open tasks, no running sessions and limits hidden. For a comparable capture, pass `-islands.panelVisible YES -islands.panelWidth 300` to the isolated debug executable. Use separate steps to change the view and to capture it after layout.

```json
[
  {"section":"workspace","appearance":"dark","windowSize":[1180,720]},
  {"wait":0.6,"snapshot":"/tmp/adel-workspace-dark.png"},
  {"appearance":"light"},
  {"wait":0.6,"snapshot":"/tmp/adel-workspace-light.png"}
]
```

In Agents, `{"section":"agents","builtInAgent":0}` selects the first installed CLI and `{"customAgent":0}` selects the first loaded profile. Use `"of":"task"` or `"of":"settings"` on snapshot steps to capture those windows explicitly.
