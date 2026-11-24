# TracKing Workout Template (v1)

How the app should read `TracKing Workout Template.xlsx`. The layout follows the UCI macro plan: a week header, then numbered units per day, with timed sets, exercises, and group-specific times and notes split onto their own sheets so every row has a fixed shape.

## Identify the file

- Hidden sheet `Lists`: `B1` = `TracKing Workout Plan`, `B2` = version (`1`). Also defined names `TemplateID`, `TemplateVersion`.
- Reject files without the ID; branch on the version if the layout changes later.

## Where the data is

Read by **Excel Table name** (or sheet name + header row 5). Every table's header row holds the exact headings below. Skip rows where `Day` is blank. Tables have empty pre-formatted rows at the end.

### Week header (defined names, all on sheet `Week`)

| Name | Type | Maps to |
|---|---|---|
| `PlanName` | text | `WeekTemplate.name` |
| `WeekOf` | Excel date, always a Monday | schedule start (`TrainingWeek.startDate`) |
| `Team`, `Season` | text | `TrainingWeek.teamName`, `.season` |
| `Phase` | list: General Prep, Specific Prep, Pre-Competition, Competition, Transition | `.phase` |
| `Meso`, `Micro` | whole number | `.mesocycle`, `.microcycle` |
| `Focus` | list: Normal, Deload, Taper, Testing, Competition (`Normal` = empty) | `.focus` |
| `Location` | text, default for every day | `PlannedDay.location` fallback |
| `Themes`, `WeekNotes` | text | `.notes` |

### Table `Days` (sheet `Week`)
`Day | Date | Session Title | Location | Practice Start | Day Notes`
- Always 7 rows, Monday first. `Date` is a formula, ignore it (use `WeekOf + index`).
- Blank `Session Title` and no units = rest day (`PlannedDay.isEmpty`).
- `Practice Start` is an Excel time (fraction of a day) -> `PlannedDay.startTime` (group `nil`).

### Table `Units` (sheet `Units`)
`Day | Unit # | Type | Title | Routines | Details`
- Key: (`Day`, `Unit #`), unique. Order units by `Unit #`.
- `Type` display -> `UnitKind`: Warm Up=warmUp, Running=running, Mobility=mobility, Drills=drills, Plyometrics=plyometrics, Strength=strength, Cool Down=coolDown, Rehab=rehab, Recovery=recovery, Lifestyle=lifestyle, Active Rest=activeRest (also in `Lists`, names `TypeList` / `TypeIDList`).
- `Routines`: comma-separated -> `seriesNames`.

### Table `Sets` (sheet `Sets`) -> `PlannedSet`
`Day | Unit # | For | Label | Sets | Reps | Distance (m) | Intensity % | Surface | Rep Rest (min) | Set Rest (min) | Goal | Goal Max | Pace /100m | Notes`
- Attach to the unit with the same (`Day`, `Unit #`). Keep row order.
- `For` -> `groupID` via the `Groups` table (blank or `Everyone` = `nil`).
- Rest columns are minutes (decimal); seconds = value x 60.
- `Goal` / `Goal Max` are **text**: `ss.xx` or `m:ss.xx`. If a goal is present, add `GroupTarget(groupID: For, pacePer100: Pace, goalSeconds: Goal, goalMaxSeconds: GoalMax)`.

### Table `Exercises` (sheet `Exercises`) -> `UnitExercise`
`Day | Unit # | For | Exercise | Sets | Reps | Notes`
- `UnitExercise` has no group; if `For` is set, prefix the notes with the group name (or add a field later).

### Table `GroupInfo` (sheet `Times & Notes`)
`Day | Unit # | For | Start Time | Note`
- `Start Time` (Excel time) -> `GroupStartTime(groupID, hour, minute)` on that unit.
- `Note` -> `GroupNote(groupID, text)` on that unit. A row may have either or both.

### Table `Groups` (sheet `Groups`)
`Group | App ID | Notes`
- Display name -> `groupID`. Defaults: Everyone(blank), Men=`men`, Women=`women`, Men's/Women's Short Sprints=`menShortSprint`/`womenShortSprint`, Men's/Women's Long Sprints=`menLongSprint`/`womenLongSprint`, Short Sprints=`shortSprint`, Long Sprints=`longSprint`, Short Hurdles=`shortHurdles`, Long Hurdles=`longHurdles`. Single athletes use `athlete.<name>`.
- Unknown IDs: offer to create the `EventGroup`, or map to an existing one by name.

## Validation the app should still do

The workbook has dropdowns, number ranges, and red highlights for rows pointing at a missing unit, but data validation can be bypassed by pasting. On import, report (don't silently drop): rows whose (`Day`, `Unit #`) has no unit, duplicate units, unparseable goals, and unknown groups.

## Reading on iOS

`.xlsx` is a zip of XML. CoreXLSX (Swift package) reads tables, shared strings, and cell values; dates/times arrive as serial numbers (days since 1899-12-30; time = fraction of a day).
