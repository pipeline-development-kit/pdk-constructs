// Lint-gate fixture: this file must fail eslint with
// @typescript-eslint/no-explicit-any. It is excluded from the normal lint run
// and from jsii compilation.
export function identity(value: any): any {
  return value;
}
