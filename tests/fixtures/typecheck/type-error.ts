// Type-check gate fixture: this file must fail `tsc --noEmit` (TS2322).
// It is excluded from the normal type check, lint run and jsii compilation.
export const count: number = "not a number";
