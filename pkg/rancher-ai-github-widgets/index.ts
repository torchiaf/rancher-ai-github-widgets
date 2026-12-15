import { importTypes } from '@rancher/auto-import';
import { IPlugin } from '@shell/core/types';
import GitHubIssuesWidget from './components/GitHubIssuesWidget.vue';

export const EXTERNAL_TOOL_PREFIX = 'rancher-ai-ui-tool-';

export default function(plugin: IPlugin): void {
  importTypes(plugin);

  plugin.metadata = require('./package.json');

  // Register GitHub UI tool widgets so rancher-ai-ui renders them inline in Liz chat messages
  plugin.register('component', `${ EXTERNAL_TOOL_PREFIX }show-github-issues`, GitHubIssuesWidget as unknown as Function);
}
