// 面板 <-> worker 的约定。worker 在 Orca 桌面端运行，通过 ssh 只读访问配置里的服务器。
export {}

export type Entry = {
  name: string
  /** d 目录, f 文件, l 失效链接, 其他为特殊文件 */
  type: string
  size: number
  mtime: number
}

declare module 'orca' {
  interface PluginRequests {
    /** 读配置：连哪台服务器、默认入口目录 */
    'remote.config': { input: Record<string, never>; output: { host: string; home: string } }
    /** 列出目录。path 可以用 ~ 开头。返回解析后的绝对路径。 */
    'remote.list': { input: { path: string }; output: { path: string; entries: Entry[] } }
    /** 读文本开头 maxBytes 字节；.gz 自动解压。 */
    'remote.readText': {
      input: { path: string; maxBytes: number }
      output: { size: number; text: string; truncated: boolean; binary: boolean }
    }
    /** 把文字写进本机剪贴板 */
    'clip.copy': { input: { text: string }; output: { ok: true } }
    /** 读二进制的一段（base64），给 PDF / 图片用。 */
    'remote.readChunk': {
      input: { path: string; offset: number; length: number }
      output: { size: number; data: string }
    }
  }
}
