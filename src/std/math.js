export default function (bsh) {
    bsh.regMethod("math.random", () => {
        //random
        const result = Math.random()
        return result
    })
    bsh.regMethod("math.randomInt", (min, max) => {
        //generating random int method
        const result = Math.floor(Math.random() * (max - min + 1)) + min;

        return result
    })
    bsh.regMethod("math.floor", (value) => {
        const result = Math.floor(value)
        return result
    })
    bsh.regMethod("math.ceil", (value) => {
        const result = Math.ceil(value)
        return result
    })
    bsh.regMethod("math.round", (value) => {
        const result = Math.round(value)
        return result
    })
    bsh.regMethod("math.trunc", (value) => {
        const result = Math.trunc(value)
        return result
    })
    
    bsh.regMethod("math.abs", (value) => {
        const result = Math.abs(value)
        return result
    })
    for (const name of ["min", "max"]) {
        bsh.regMethod(`math.${name}`, (...args) => {
            const list = Array.isArray(args[0]) ? args[0] : args;
            return Math[name](...list);
        });
    }
}