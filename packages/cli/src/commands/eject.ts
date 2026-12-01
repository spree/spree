import fs from 'node:fs'
import path from 'node:path'
import * as p from '@clack/prompts'
import { type Command, Option } from 'commander'
import pc from 'picocolors'
import { detectProject, findApiDir } from '../context.js'
import { dockerCompose, prepareDatabase } from '../docker.js'
import {
  type CarryOver,
  CarryOverError,
  type CarryOverOptions,
  carryOverDatabase,
  type DataChoice,
  DEVELOPMENT_DATABASE,
} from '../lib/carry-over-database.js'

// Switch the project from the prebuilt-image compose to the bind-mounted
// dev compose. Source under the API directory becomes live in the container —
// edits reload via Zeitwerk on next request, no rebuild needed.
//
// Image rebuilds (`spree build`) are only required for Dockerfile or
// .ruby-version changes; extensions go through `spree add` and persist in
// the bundle_cache volume.
const DEV_COMPOSE = 'docker-compose.dev.yml'

export function registerEjectCommand(program: Command) {
  program
    .command('eject')
    .description('Switch to the dev compose: bind-mount the backend source with hot reload')
    .addOption(
      new Option(
        '--copy-data',
        'copy your current data to the development database, without asking',
      ).conflicts('fresh'),
    )
    .option('--fresh', 'start with a new, empty development database, without asking')
    .action(async (flags: { copyData?: boolean; fresh?: boolean }) => {
      try {
        await ejectProject(detectProject().projectDir, {
          data: flags.fresh ? 'fresh' : flags.copyData ? 'copy' : 'ask',
        })
      } catch (error) {
        if (!(error instanceof CarryOverError)) throw error
        console.error(`\n${pc.red('Error:')} ${error.message}\n`)
        process.exit(1)
      }
    })
}

/** `ask` lets the developer choose, when there is data to copy and a terminal to ask in. */
export type EjectData = DataChoice | 'ask'

/**
 * Ask in a terminal; copy where there is nobody to ask. Copying is the choice
 * that leaves a script or an agent with a project that still works: the
 * admin account and the API keys are in that data.
 */
function askOrCopy(): CarryOverOptions['data'] {
  return process.stdin.isTTY ? askWhatToDoWithData : copyUnasked
}

async function copyUnasked(): Promise<DataChoice> {
  console.log(
    `There is no terminal to ask in, so your current data is copied. To start from scratch, run ${pc.bold('spree eject --fresh')} instead.\n`,
  )
  return 'copy'
}

async function askWhatToDoWithData(source: string): Promise<DataChoice> {
  const answer = await p.select<DataChoice>({
    message: `The ejected project uses a new database, ${DEVELOPMENT_DATABASE}. What should it start with?`,
    options: [
      {
        value: 'copy',
        label: 'Copy my current data',
        hint: `the admin account, products, orders, settings and API keys; ${source} stays untouched`,
      },
      {
        value: 'fresh',
        label: 'Start from scratch',
        hint: `a new, empty database; ${source} stays untouched`,
      },
    ],
  })
  if (p.isCancel(answer)) {
    p.cancel('Nothing was ejected.')
    process.exit(0)
  }
  return answer
}

/**
 * Swap in the dev compose, bring the current data across, prepare the database
 * and start the stack. Exits the process when the project has no API directory
 * or no dev compose to eject to.
 */
export async function ejectProject(
  projectDir: string,
  { data = 'ask' }: { data?: EjectData } = {},
): Promise<void> {
  const apiDir = findApiDir(projectDir)
  const apiPath = path.join(projectDir, apiDir)
  if (!fs.existsSync(apiPath)) {
    console.error(`\n${pc.red('Error:')} No ${apiDir}/ directory found.\n`)
    process.exit(1)
  }

  const devCompose = path.join(projectDir, DEV_COMPOSE)
  if (!fs.existsSync(devCompose)) {
    console.error(`\n${pc.red('Error:')} No docker-compose.dev.yml found.\n`)
    process.exit(1)
  }

  // Replace docker-compose.yml with the dev version.
  //
  // Projects scaffolded before create-spree-app 1.0.3 shipped a dev
  // compose that bind-mounts the project root (`.:/rails`) instead of
  // the API directory — rewrite it so the container finds bin/rails.
  let composeContent = fs.readFileSync(devCompose, 'utf-8')
  if (composeContent.includes('- .:/rails')) {
    composeContent = composeContent.replace('- .:/rails', `- ./${apiDir}:/rails`)
    fs.writeFileSync(devCompose, composeContent)
  }
  // Older dev composes check postgres over the unix socket, which the
  // image's temporary init server also answers on a brand-new volume —
  // so dependants started against a server that was about to restart.
  // Only the real server listens on TCP.
  if (composeContent.includes('test: pg_isready -U postgres')) {
    composeContent = composeContent.replace(
      'test: pg_isready -U postgres',
      'test: pg_isready -h 127.0.0.1 -U postgres',
    )
    fs.writeFileSync(devCompose, composeContent)
  }

  console.log(`\n${pc.bold(`Switching to dev compose (bind-mounts ./${apiDir})...`)}\n`)

  // The dev environment uses its own spree_development database, and the
  // app server exits when it is missing — copy the current data into it, or
  // create it, then migrate. The dev compose has `build:` defined, so this
  // first `run` also builds the image — no separate explicit build step needed.
  //
  // The copy reads the stack that is running now. The steps after it run
  // against the dev compose directly, and docker-compose.yml
  // is swapped only once they succeed: the swapped file is what marks a
  // project ejected, so an interrupted eject still reads as prebuilt and
  // the next command that needs it ejects again.
  const carryOver = await carryOverDatabase(projectDir, {
    apiPath,
    data: data === 'ask' ? askOrCopy() : data,
  })

  console.log(`${pc.bold('Preparing the development database...')}\n`)
  await prepareDatabase(projectDir, { stdio: 'inherit', composeFile: DEV_COMPOSE })
  await dockerCompose(['-f', DEV_COMPOSE, 'up', '-d'], projectDir, { stdio: 'inherit' })

  // Written beside it and renamed over it, so an interrupted write never
  // leaves a half-written compose file.
  const compose = path.join(projectDir, 'docker-compose.yml')
  fs.writeFileSync(`${compose}.tmp`, composeContent)
  fs.renameSync(`${compose}.tmp`, compose)

  p.note(
    [
      `The backend is now bind-mounted from ${pc.bold(`./${apiDir}`)} — edits are live.`,
      '',
      ...databaseNote(carryOver),
      '',
      'You can now customize:',
      `  ${pc.dim(`${apiDir}/app/`)}             — models, controllers, services (instant reload)`,
      `  ${pc.dim(`${apiDir}/config/`)}          — backend configuration (instant reload)`,
      `  ${pc.dim(`${apiDir}/Gemfile`)}          — add extensions via ${pc.bold('spree add <extension>')}`,
      '',
      `Rebuild only on Dockerfile or runtime version changes: ${pc.bold('spree build')}`,
    ].join('\n'),
    'Ejected!',
  )
}

function databaseNote(carryOver: CarryOver): string[] {
  const database = pc.bold(DEVELOPMENT_DATABASE)
  switch (carryOver) {
    case 'copied':
      return [
        `The dev stack uses its own ${database} database, a copy of the data`,
        'you had. The database you ran before is untouched.',
      ]
    case 'kept':
      return [
        `The dev stack uses the ${database} database that was already here,`,
        `left by an earlier eject. Nothing was copied into it. Empty it with ${pc.bold('spree db:reset')}.`,
      ]
    case 'new':
      return [
        `The dev stack uses its own ${database} database (just created and`,
        `seeded). Load demo products with ${pc.bold('spree sample-data')}.`,
      ]
  }
}
