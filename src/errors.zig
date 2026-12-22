pub const RuntimeError = error{
    TypeMismatch,
    DivisionByZero,
    UndefinedVariable,
    OutOfMemory,
    WrongArgCount,
    StackOverflow,
};
