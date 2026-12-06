import type { ReactNode } from 'react'

type Block =
  | { kind: 'heading'; level: number; text: string }
  | { kind: 'paragraph'; text: string }
  | { kind: 'list'; ordered: boolean; items: string[] }
  | { kind: 'code'; text: string }
  | { kind: 'quote'; text: string }
  | { kind: 'rule' }

const LIST_ITEM = /^\s*(?:([-*+])|(\d+)[.)])\s+(.*)$/

export function parseBlocks(markdown: string): Block[] {
  const lines = markdown.replace(/\r\n?/g, '\n').split('\n')
  const blocks: Block[] = []
  let index = 0
  while (index < lines.length) {
    const line = lines[index]
    if (!line.trim()) {
      index++
      continue
    }
    if (line.trimStart().startsWith('```')) {
      const code: string[] = []
      index++
      while (index < lines.length && !lines[index].trimStart().startsWith('```')) code.push(lines[index++])
      index++
      blocks.push({ kind: 'code', text: code.join('\n') })
      continue
    }
    const heading = /^(#{1,6})\s+(.*?)\s*#*\s*$/.exec(line)
    if (heading) {
      blocks.push({ kind: 'heading', level: heading[1].length, text: heading[2] })
      index++
      continue
    }
    if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(line)) {
      blocks.push({ kind: 'rule' })
      index++
      continue
    }
    if (line.startsWith('>')) {
      const quote: string[] = []
      while (index < lines.length && lines[index].startsWith('>')) quote.push(lines[index++].replace(/^>\s?/, ''))
      blocks.push({ kind: 'quote', text: quote.join(' ') })
      continue
    }
    const item = LIST_ITEM.exec(line)
    if (item) {
      const ordered = item[2] !== undefined
      const items: string[] = []
      while (index < lines.length) {
        const next = LIST_ITEM.exec(lines[index])
        if (next && (next[2] !== undefined) === ordered) items.push(next[3])
        else if (items.length && /^\s{2,}\S/.test(lines[index])) items[items.length - 1] += ' ' + lines[index].trim()
        else break
        index++
      }
      blocks.push({ kind: 'list', ordered, items })
      continue
    }
    const paragraph: string[] = []
    while (index < lines.length && lines[index].trim() && !/^(#{1,6}\s|```|>)/.test(lines[index]) && !LIST_ITEM.exec(lines[index])) {
      paragraph.push(lines[index++].trim())
    }
    blocks.push({ kind: 'paragraph', text: paragraph.join(' ') })
  }
  return blocks
}

const INLINE = /(`[^`]+`)|(\*\*[^*]+\*\*|__[^_]+__)|(\*[^*\s][^*]*\*|_[^_\s][^_]*_)|(\[[^\]]+\]\([^)\s]+\))/

export function renderInline(text: string): ReactNode[] {
  const nodes: ReactNode[] = []
  let rest = text
  let key = 0
  while (rest) {
    const match = INLINE.exec(rest)
    if (!match) {
      nodes.push(rest)
      break
    }
    if (match.index > 0) nodes.push(rest.slice(0, match.index))
    const token = match[0]
    if (match[1]) nodes.push(<code key={key++}>{token.slice(1, -1)}</code>)
    else if (match[2]) nodes.push(<strong key={key++}>{renderInline(token.slice(2, -2))}</strong>)
    else if (match[3]) nodes.push(<em key={key++}>{renderInline(token.slice(1, -1))}</em>)
    else {
      const [, label, href] = /^\[([^\]]+)\]\(([^)\s]+)\)$/.exec(token)!
      nodes.push(/^https?:\/\//i.test(href)
        ? <a key={key++} href={href} target="_blank" rel="noreferrer">{renderInline(label)}</a>
        : <span key={key++}>{renderInline(label)}</span>)
    }
    rest = rest.slice(match.index + token.length)
  }
  return nodes
}

export function Markdown({ text }: { text: string }) {
  return (
    <div className="markdown">
      {parseBlocks(text).map((block, index) => {
        switch (block.kind) {
          case 'heading': {
            const Tag = `h${Math.min(6, block.level + 1)}` as 'h2'
            return <Tag key={index}>{renderInline(block.text)}</Tag>
          }
          case 'paragraph': return <p key={index}>{renderInline(block.text)}</p>
          case 'quote': return <blockquote key={index}>{renderInline(block.text)}</blockquote>
          case 'code': return <pre key={index}><code>{block.text}</code></pre>
          case 'rule': return <hr key={index} />
          case 'list': {
            const items = block.items.map((item, itemIndex) => <li key={itemIndex}>{renderInline(item)}</li>)
            return block.ordered ? <ol key={index}>{items}</ol> : <ul key={index}>{items}</ul>
          }
        }
      })}
    </div>
  )
}
