import React from 'react';
import { Link } from 'react-router-dom';
import styles from '../style/Header.module.css'

export const Header: React.FC = () => {
    return (
        <header className={styles.headerContainer}>
        <div className={styles.navigationLinks}>
            <Link to="/" className={styles.navLink}>Дом</Link>
            <Link to="/top" className={styles.navLink}>Топ</Link>
            <Link to="/catalog" className={styles.navLink}>Каталог</Link>
            <button className={styles.searchButton}><img src="/search.svg" alt="" /></button>
        </div>
        <div className={'#'}>
            <button className={styles.authenticationButton}>Войти</button>
        </div>
    </header>
    );
  }
  