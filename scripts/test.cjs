const fs = require('node:fs')
const { spawnSync } = require('node:child_process')

// Enumerate explicitly: Node 20 on Windows does not expand tests/*.test.cjs.
const files = fs.readdirSync('tests').filter(name => name.endsWith('.test.cjs')).sort().map(name => 'tests/' + name)
if (!files.length) throw new Error('No regression test files found')
const result = spawnSync(process.execPath, ['--test', ...files], { stdio: 'inherit' })
if (result.error) throw result.error
process.exit(result.status ?? 1)
