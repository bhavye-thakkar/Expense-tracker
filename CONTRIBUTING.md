# Contributing to Spendscape

Thanks for taking the time to help. Issues and pull requests are welcome at
[bhavye-thakkar/Expense-tracker](https://github.com/bhavye-thakkar/Expense-tracker).

## Reporting bugs

Search the [open issues](https://github.com/bhavye-thakkar/Expense-tracker/issues) first. If it isn't there,
[open a new one](https://github.com/bhavye-thakkar/Expense-tracker/issues/new) with:

- a clear title,
- the steps to reproduce it, what you expected, and what happened instead,
- your platform (Android / web / desktop, OS version) and how you ran the backend,
- screenshots or the error output, in a code block.

## Suggesting features

[Open an issue](https://github.com/bhavye-thakkar/Expense-tracker/issues/new) that describes the problem the
feature solves and how you'd expect it to work.

## Pull requests

1. Fork the repo and create a branch from `main`.
2. Make your change. Keep the existing behaviour working.
3. Run the tests and make sure they pass:
   - backend: `pytest backend/tests`
   - frontend: `cd frontend && flutter test`
4. Update the README if you changed setup steps or features, and add new Python dependencies to
   `backend/requirements.txt`.
5. Open the pull request and describe what changed and why.

## Commit messages

- Use the imperative mood: "Add budget chart", not "Added budget chart".
- Keep the first line under 72 characters.
- Reference related issues in the body.

## Code of Conduct

Everyone taking part is expected to follow the [Code of Conduct](Code_Of_Conduct.md).
