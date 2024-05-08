import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { DreamLibApi } from '../components/DreamLibApi/DreamLibApi';

export const Home: React.FC = () => {
  const [TitlesList, setTitlesList] = useState([]);

  useEffect(() => {
    DreamLibApi.getTitles()
      .then((titles) => {
        setTitlesList(titles);
      })
      .catch((error) => {
        console.error('Ошибка при получении данных:', error);
      });
  }, []);

  return (
    <div className="Carousel-Recommendations">
      {TitlesList.map(({ TitleID, ImageTitle, TypeID, rating, TitleName }, index) => (
        <Link to={`/manga/${TitleID}/`} className="Manga-Recomendation_link" key={index}>
          <div className="mangaCard">
            <img src={ImageTitle} alt="Обложка манги" className="mangaImage" />
            <div className='mangainfo'>
              <p className="mangaType">{TypeID}</p>
              <p className="mangaRating">{rating}</p>
            </div>
            <h4 className="mangaTitle">{TitleName}</h4>
          </div>
        </Link>
      ))}
    </div>
  );
}
