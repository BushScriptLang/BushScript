## Table module

> [!NOTE]
> Indexing in the language starts at zero.

### main functions

```lua
table.push(tbl, value)
```
- appends `value` to the end of the array part of `tbl` 

```lua
table.pop(tbl)
```
- removes and returns the last element from the array part of `tbl`, or returns `null` if the array is empty.

```lua
table.insert(tbl, index, value)
```
- inserts `value` into the array part of `tbl` `index` (from `0` to the current array length), shifting subsequent elements to the right

```lua
table.remove(tbl, index)
```
- removes and returns the element `index` from the array part of `tbl`, shifting subsequent elements to the left.

```lua
table.keys(tbl)
```
- returns a new table whose array part contains all string field keys of `tbl`.
---
[About](../about.md) · [Download](https://github.com/BushScriptLang/BushScript/releases) · [Documentation](../docs.md) · [Changelog](../changelog.md)
