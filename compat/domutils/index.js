// Cheerio and renderkid still use the domutils 2/3 API via css-select and
// htmlparser2. Keep the removed exports while using the upstream fixes for
// getFeed and removeSubsets. Remove this bridge when both trees support v4.
export * from 'domutils-fixed';
export {isTag, isCDATA, isText, isComment, isDocument, hasChildren} from 'domhandler';

export function findOneChild(test, nodes) {
  return nodes.find(test);
}
