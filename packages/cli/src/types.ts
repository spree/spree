// `docker` reaches the app through the project's Docker Compose stack;
// `direct` runs backend commands in the current environment (SPREE_CLI_RUNNER=direct).
export type ProjectMode = 'docker' | 'direct'

export interface ProjectContext {
  mode: ProjectMode
  projectDir: string
  port: number
}
