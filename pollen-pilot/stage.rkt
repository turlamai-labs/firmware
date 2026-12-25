#lang racket/base
(require racket/path folio/publication)

(define title "嵌入式软件是怎么立起来的 · 吉人")

;; Folio stages the chapters, writes the reader template of the chapter
;; directory and fills the homepage directory from the manifest.
(define entries
  (markdown-chapters "chapters"
                     #:url (lambda (source slug) (string-append "ch/" slug ".html"))))

(write-chapter-index
 (hasheq 'title "嵌入式软件是怎么立起来的" 'id "firmware"
         'repository "turlamai-labs/firmware" 'branch "main")
 entries)

(write-chapter-templates! entries title)
