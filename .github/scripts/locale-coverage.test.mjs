import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { catalog, files, validate } from './locale-sync.mjs'

test('all maintained files are static data and each locale has the full set of keys', () => {
    const current = catalog(new Map(files.map(path => [path, readFileSync(path, 'utf8')])))
    assert.doesNotThrow(() => validate(current))
})
