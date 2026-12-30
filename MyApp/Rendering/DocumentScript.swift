import Foundation

/// JavaScript that typesets a `NoteDocument` (via its `renderJSON`) in the bundled
/// KaTeX page (`katex.html`): a title, prose paragraphs (with inline math) in KaTeX's
/// Computer Modern style font, centered display equations, and side-by-side columns.
///
/// Run `source` once after the page loads; it defines `window.renderDocument(json,
/// fontSize, forPrint)`, which returns `{ ok, height }`. `ok` is false if any equation
/// isn't valid LaTeX; each equation renders on its own, so one bad line shows as red
/// source without hiding the rest. Used by the in-app preview and the PDF export, so
/// the two always match.
nonisolated enum DocumentScript {
    static let source = #"""
    (function () {
      if (window.renderDocument) { return; }

      const style = document.createElement('style');
      style.textContent = `
        #math.doc { display: block; min-width: 0; text-align: left; padding: 8px 14px;
                    font-family: KaTeX_Main, 'Times New Roman', serif; line-height: 1.4; }
        #math.doc h1 { font-size: 1.45em; font-weight: bold; margin: 0 0 0.6em; }
        #math.doc .gap { height: 0.9em; }
        #math.doc .cols { display: flex; justify-content: space-between; align-items: flex-start; margin: 0.35em 0; }
        #math.doc .col { min-width: 0; }
        #math.doc .col > p:first-child, #math.doc .col > .katex-display:first-child { margin-top: 0; }
        #math.doc p { margin: 0.35em 0; text-align: justify; hyphens: auto; }
        #math.doc.card p { text-align: left; hyphens: manual; }
        #math.doc .katex-display { margin: 0.35em 0; overflow-x: auto; overflow-y: hidden; }
        #math.doc .pending { color: #999; text-align: center; margin: 0.35em 0; }
        #math.doc .bad { color: #d33; text-align: center; margin: 0.35em 0; white-space: pre-wrap;
                         font-family: ui-monospace, Menlo, monospace; font-size: 0.85em; }
        #math.doc.print { padding: 0; color: #000; }
      `;
      document.head.appendChild(style);

      function escapeHTML(text) {
        return String(text).replace(/[&<>"]/g, function (c) {
          return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c];
        });
      }

      // width: lay out at exactly this width (the view's), not the page's, which can lag
      // behind the view's size and wrap differently from what's shown.
      // fitHeight: typeset smaller (down to 7px) until it fits that tall. Only the newest
      // call touches the page: an older one still running stops at its next step.
      window.renderDocument = async function (json, fontSize, forPrint, forCard, fitHeight, width) {
        const token = (window.__renderToken = (window.__renderToken || 0) + 1);
        const doc = JSON.parse(json);
        const root = document.getElementById('math');

        let ok = true;
        function math(latex, display) {
          try {
            return katex.renderToString(latex, { displayMode: display, throwOnError: true, strict: 'ignore' });
          } catch (e) {
            ok = false;
            return display ? '<div class="bad">' + escapeHTML(latex) + '</div>'
                           : '<span class="bad">' + escapeHTML(latex) + '</span>';
          }
        }
        function inlines(items) {
          let html = '';
          items.forEach(function (item, i) {
            // Space between pieces, but not before closing punctuation.
            if (i > 0 && !(item.kind === 'text' && /^[,.;:!?)]/.test(item.text))) { html += ' '; }
            html += item.kind === 'math' ? math(item.text, false) : escapeHTML(item.text);
          });
          return html;
        }
        function parts(list) {
          let html = '';
          for (const part of list) {
            if (part.kind === 'paragraph') {
              html += '<p>' + inlines(part.inlines) + '</p>';
            } else if (part.kind === 'equations') {
              for (const row of part.rows) { html += math(row, true); }
            } else if (part.kind === 'columns') {
              html += '<div class="cols">';
              for (const column of part.columns) {
                html += '<div class="col" style="flex: 0 0 ' + (column.width * 100) + '%">' + parts(column.parts) + '</div>';
              }
              html += '</div>';
            } else if (part.kind === 'gap') {
              html += '<div class="gap"></div>';
            } else if (part.kind === 'pending') {
              html += '<div class="pending">⋯</div>';
            } else if (part.kind === 'unreadable') {
              html += '<div class="bad">(line ' + part.line + ': couldn’t read)</div>';
            }
          }
          return html;
        }

        const html = (doc.title ? '<h1>' + escapeHTML(doc.title) + '</h1>' : '') + parts(doc.parts);
        const stale = function () { return token !== window.__renderToken; };
        async function layout(size) {
          // Cards are narrow: prose on them is left-aligned, not justified like a page.
          root.className = forPrint ? 'doc print' : (forCard ? 'doc card' : 'doc');
          root.style.fontSize = size + 'px';
          root.style.boxSizing = 'border-box';
          root.style.width = width ? width + 'px' : '';
          root.innerHTML = html;
          // Measure only in the fonts it will show in. fonts.ready alone can resolve before
          // the prose font has even started loading, and the fallback wraps differently.
          void root.offsetHeight;
          try { await document.fonts.load(size + 'px KaTeX_Main'); } catch (e) {}
          await document.fonts.ready;
          // On a card, an equation wider than the card is typeset smaller to fit (down
          // to 60%), so it isn't cut off; past that it still scrolls sideways.
          if (forCard) {
            root.querySelectorAll('.katex-display').forEach(function (d) {
              const over = d.scrollWidth / Math.max(1, d.clientWidth);
              if (over > 1.01) { d.style.fontSize = Math.max(0.6, 0.98 / over) + 'em'; }
            });
          }
          return Math.ceil(root.scrollHeight);
        }
        let size = fontSize;
        let height = await layout(size);
        // Padding doesn't shrink with the type, so refine a few times.
        for (let i = 0; i < 5 && fitHeight && height > fitHeight + 1 && size > 7; i++) {
          if (stale()) { return { ok: ok, height: height, stale: true }; }
          size = Math.max(7, size * fitHeight / height * 0.95);
          height = await layout(size);
        }
        return { ok: ok, height: height, stale: stale() };
      };
    })();
    """#
}
