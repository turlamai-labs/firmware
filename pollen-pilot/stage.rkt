#lang racket/base
(require racket/file racket/path racket/string folio/publication)

(define root (publication-root))
(define title "嵌入式软件是怎么立起来的 · 吉人")
(define chapters "chapters")
(define output (build-path root "ch"))

(define entries
  (for/list ([p (in-list (sort (filter (lambda (p) (regexp-match? #rx"[.]md$" (path->string p)))
                                          (directory-list chapters))
                              string<? #:key path->string))])
    (define slug (substring (path->string p) 0 (- (string-length (path->string p)) 3)))
    (define url (string-append "ch/" slug ".html"))
    (markdown-chapter (build-path chapters p) slug url (build-path root (string-append url ".pmd")))))

(write-chapter-index
 (hasheq 'title "嵌入式软件是怎么立起来的" 'id "firmware"
         'repository "turlamai-labs/firmware" 'branch "main")
 entries)

(display-to-file (string-replace (chapter-template title "../" "") " data-slug=\"\"" "")
                 (build-path output "template.html"))
(define homepage-template (build-path root "template.html"))
(define original-template (file->string homepage-template))
(check (string-contains? original-template "<!-- STATIC_TOC -->") "Missing static TOC marker")
(display-to-file
 (string-replace original-template "<!-- STATIC_TOC -->"
                 (grouped-directory entries (call-with-input-file "pollen-pilot/directory.rktd" read)))
 homepage-template #:exists 'truncate/replace)
