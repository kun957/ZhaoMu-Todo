/**
 * wrangler 的 Text 规则会把 .html 当字符串导入（见 wrangler.toml 的 [[rules]]）。
 * 这份声明只是让 tsc 认识这个 import。
 */
declare module '*.html' {
  const content: string;
  export default content;
}
