import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { test } from 'node:test'
import { changedFiles, changedLines, mergeBase } from './changes.mts'
import { testEnv, testRepo } from './test-repo.mts'

process.env = testEnv

const body = 'one\ntwo\nthree\nfour\nfive\n'

test('changedFiles lists committed, uncommitted, untracked and deleted files', (t) => {
  const repo = testRepo(t, { 'a.rb': body, 'b.rb': body, 'gone.rb': body, 'same.rb': body })
  repo.write('a.rb', 'committed\n')
  repo.commit()
  repo.write('b.rb', 'uncommitted\n')
  repo.write('ünïcode file.rb', body)
  fs.rmSync(path.join(repo.root, 'gone.rb'))

  assert.deepEqual(changedFiles(repo.root, mergeBase(repo.root)!).sort(), [
    'a.rb',
    'b.rb',
    'gone.rb',
    'ünïcode file.rb',
  ])
})

test('mergeBase prefers origin/main to a main that is behind it', (t) => {
  const repo = testRepo(t, { 'a.rb': body })
  repo.write('merged.rb', body)
  repo.commit()
  repo.git('update-ref', 'refs/remotes/origin/main', 'HEAD')
  repo.write('mine.rb', body)
  repo.commit()

  assert.deepEqual(changedFiles(repo.root, mergeBase(repo.root)!), ['mine.rb'])
})

test('changedLines gives added and changed lines, and null for a new file', (t) => {
  const repo = testRepo(t, { 'edited.rb': body, 'cut.rb': body, 'old.rb': body })
  repo.write('edited.rb', 'one\nTWO\nthree\nfour\nfive\nsix\nseven\n')
  repo.write('cut.rb', 'one\nfive\n')
  repo.git('mv', 'old.rb', 'renamed.rb')
  repo.write('renamed.rb', `${body}six\n`)
  repo.write('new.rb', 'nothing like the renamed file\n')
  repo.commit()

  const files = ['edited.rb', 'cut.rb', 'renamed.rb', 'new.rb']
  const lines = changedLines(repo.root, mergeBase(repo.root)!, files)
  assert.deepEqual(lines.get('edited.rb'), new Set([2, 6, 7]))
  assert.deepEqual(lines.get('cut.rb'), new Set())
  assert.deepEqual(lines.get('renamed.rb'), new Set([6]))
  assert.equal(lines.get('new.rb'), null)
})
