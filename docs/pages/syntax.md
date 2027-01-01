# Syntax refense

### Native Functions

//TODO


### Variables

```javascript
let x = 1
```
- define a variable

---

```javascript
x = 1
```
- assigning a value to an existing variable

### Functions

```lua
fn add(a, b) 
    return a + b
end
```
- define a function

```lua
add(1, 2)
```
- call function

### Comments

```c
//comment
```


### Conditions and loops

```javascript
if (true) //condition in ()
    //code
else 
    //code    
end
```
- if/else conditions

```javascript
while (true) //condition in ()
    //code
end
```

### Operators

BushScript supports the following binary operators: `+, -, *, /, =, !=, <, <=, >, >=, and, or` and the following unary operators: `-(negate), !`

the language uses strict dynamic typing. The compatibility of values ​​is determined by whether they support the requested operation or interface. Attempting to apply an operator to incompatible types (for example, 1 + "hello") will result in an error.

the language also features concatenation (`..`, used like `let x = "2 +" .. 1`), but __every concatenation operation permanently occupies memory.__

### Data Types

Number - f64 num

String - u8 str

Table - table

Boolean - logic boolean value

Function - function

NativeFn - type for native functions (eg. log())

### Reserved words

described in src/token.zig

`let ,if ,while ,else ,fn ,for ,null ,true ,false ,return ,end ,and ,or,`  
    
    

---
[About](../about.md) · [Download](https://github.com/BushScriptLang/BushScript/releases) · [Documentation](../docs.md) · [Changelog](../changelog.md)