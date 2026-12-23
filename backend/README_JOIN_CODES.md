# Inviting employees

One invitation is for one person: **name, email, code** (migration 0026).

1. The owner enters name and email, chooses venues and permissions, and gets a code like `K7QM-4TX9`, shown once.
2. The employee presses **I have a code** under the sign-in and enters email and code. Only when both fit, the app shows the venue and asks for a PIN.
   Digits only are the code of a new business owner, so the same screen serves both.
3. From then on the employee signs in on the normal form with email and PIN. No venue is listed before that, and nothing about venues stays on the device.

- `join-code-create`: owner only. A new code replaces an older open one for the same email.
- `join-code-redeem`: without a PIN it checks, with a PIN it joins. Inviting somebody again gives them a new PIN and ends the old sign-in.
- `employee-pin-login`: email and PIN. Who works at several venues chooses one after the right PIN.

Name and email are stored encrypted for the owner. The server compares keyed hashes (`PIN_PEPPER`). Wrong attempts are counted per email and per network in
`worker_sign_ins`, which is emptied after two days.
