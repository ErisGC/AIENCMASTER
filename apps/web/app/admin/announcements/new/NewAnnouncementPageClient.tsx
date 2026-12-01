'use client';

import { useRef, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';

import { adminCreateAnnouncement } from '@/app/lib/admin-announcements';
import styles from './page.module.css';

export function NewAnnouncementPageClient() {
  const router = useRouter();
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const filesRef = useRef<File[]>([]);

  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [author, setAuthor] = useState('');
  const [authorPosition, setAuthorPosition] = useState('');
  const [files, setFiles] = useState<File[]>([]);
  const [submitting, setSubmitting] = useState(false);

  function resetFileInput() {
    if (fileInputRef.current) {
      fileInputRef.current.value = '';
    }
  }

  function handleAddFiles(e: React.ChangeEvent<HTMLInputElement>) {
    const selectedFiles = e.target.files;
    if (!selectedFiles) return;

    const newFiles = Array.from(selectedFiles);
    filesRef.current = [...filesRef.current, ...newFiles];
    setFiles([...filesRef.current]);
    resetFileInput();
  }

  function removeFile(index: number) {
    filesRef.current = filesRef.current.filter((_, i) => i !== index);
    setFiles([...filesRef.current]);
    resetFileInput();
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (submitting) return;

    setSubmitting(true);

    const form = new FormData();
    form.append('title', title);
    form.append('description', description);
    form.append('author', author.trim());
    form.append('authorPosition', authorPosition.trim());

    filesRef.current.forEach((file) => {
      form.append('files', file);
    });

    try {
      await adminCreateAnnouncement(form);
      router.push('/admin/announcements?ok=creado');
      router.refresh();
    } catch (err) {
      setSubmitting(false);
      alert(
        err instanceof Error && err.message
          ? `No se pudo crear el anuncio. ${err.message}`
          : 'Error creando el anuncio',
      );
    }
  }

  return (
    <main className={styles.container}>
      <form onSubmit={handleSubmit} className={styles.form}>
        <header className={styles.header}>
          <h1>Nuevo anuncio</h1>
          <p>Publica información oficial con archivos adjuntos</p>
        </header>

        <p className={styles.guia}>
          Publica solo información general: eventos, directrices de alcance
          general y avisos. No publiques circulares internas, actas, procesos
          disciplinarios ni datos de miembros. Si el anuncio también se envía
          por correo o por Drive, usa exactamente el mismo texto.
        </p>

        <div className={styles.field}>
          <label>Título</label>
          <input value={title} onChange={(e) => setTitle(e.target.value)} required />
        </div>

        <div className={styles.field}>
          <label>Descripción</label>
          <textarea
            rows={6}
            value={description}
            onChange={(e) => setDescription(e.target.value)}
            required
          />
        </div>

        <div className={styles.field}>
          <label>Quién firma</label>
          <input
            value={author}
            onChange={(e) => setAuthor(e.target.value)}
            placeholder="Nombre completo"
            maxLength={120}
            required
          />
        </div>

        <div className={styles.field}>
          <label>Cargo de quien firma</label>
          <input
            value={authorPosition}
            onChange={(e) => setAuthorPosition(e.target.value)}
            placeholder="Ej: Representante legal"
            maxLength={120}
            required
          />
        </div>

        <div className={`${styles.field} ${styles.attachments}`}>
          <label>Archivos adjuntos (opcional)</label>
          <small className={styles.guiaCorta}>
            Si una foto muestra personas, súbela solo con su autorización (con
            menores de edad, la de sus padres o acudientes).
          </small>

          <input
            ref={fileInputRef}
            type="file"
            name="files"
            multiple
            className={styles.hiddenInput}
            onChange={handleAddFiles}
          />

          {files.length > 0 && (
            <div className={styles.fileList}>
              {files.map((file, i) => (
                <div key={i} className={styles.fileItem}>
                  <span>{file.name}</span>
                  <button type="button" onClick={() => removeFile(i)}>
                    ×
                  </button>
                </div>
              ))}
            </div>
          )}

          <button
            type="button"
            className={styles.addFile}
            onClick={() => fileInputRef.current?.click()}
          >
            + Añadir archivo
          </button>
        </div>

        <footer className={styles.footer}>
          <Link href="/admin/announcements" className={styles.cancelLink}>
            Cancelar
          </Link>
          <button type="submit" disabled={submitting}>
            {submitting ? 'Publicando…' : 'Crear anuncio'}
          </button>
        </footer>
      </form>
    </main>
  );
}
